import AVFAudio
import CallCueCore
import Speech

enum SpeechError: LocalizedError {
    case languageUnavailable
    case formatUnavailable

    var errorDescription: String? {
        switch self {
        case .languageUnavailable: "這台 Mac 不支援台灣國語的語音辨識。"
        case .formatUnavailable: "無法把聲音轉成語音辨識需要的格式。"
        }
    }
}

/// Turns one speaker's sound into text on this Mac. Each speaker needs a separate run.
enum SpeechPipeline {
    struct Update: Sendable {
        /// Seconds since listening started, by when the words were spoken.
        let start: Double
        let text: String
        let isFinal: Bool
    }

    /// What is known about one chunk of sound as it arrives.
    struct Sound: Sendable {
        let peak: Float
        let seconds: Double
        /// The rate it really arrived at, or nil while that is still being measured.
        let rate: Double?
        let channels: Int
    }

    /// What recognition needs, checked before any sound is captured.
    struct Setup: Sendable {
        fileprivate let locale: Locale
        fileprivate let format: AVAudioFormat

        /// Each run needs its own.
        fileprivate static func transcriber(for locale: Locale) -> SpeechTranscriber {
            var preset = SpeechTranscriber.Preset.progressiveTranscription
            preset.attributeOptions.insert(.audioTimeRange)
            return SpeechTranscriber(locale: locale, preset: preset)
        }
    }

    /// Downloads the language model if needed. A `SpeechError` means trying again cannot help.
    static func prepare() async throws -> Setup {
        guard
            let locale = await SpeechTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: "zh_TW"))
        else { throw SpeechError.languageUnavailable }
        let transcriber = Setup.transcriber(for: locale)
        if let request = try await AssetInventory.assetInstallationRequest(
            supporting: [transcriber])
        {
            try await request.downloadAndInstall()
        }
        guard
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [transcriber])
        else { throw SpeechError.formatUnavailable }
        return Setup(locale: locale, format: format)
    }

    /// Runs until `audio` ends and its last words are recognized, or until the sample rate changes.
    /// The capture then has to be opened again.
    /// - Parameter origin: When listening started, on `HostClock`.
    static func run(
        _ setup: Setup, audio: AsyncStream<CapturedAudio>, origin: Double,
        onSound: @escaping @Sendable (Sound) async -> Void,
        onUpdate: @escaping @Sendable (Update) async -> Void
    ) async throws {
        let transcriber = Setup.transcriber(for: setup.locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await result in transcriber.results {
                    for update in updates(from: result) { await onUpdate(update) }
                }
            }
            group.addTask {
                defer { inputBuilder.finish() }
                var feeder = Feeder(setup: setup, origin: origin, inputs: inputBuilder)
                var check: RateCheck?
                // The first second waits until the rate is known, so none of it is lost or garbled.
                var waiting: [CapturedAudio] = []
                for await chunk in audio {
                    let stated = chunk.buffer.format.sampleRate
                    var updated = check ?? RateCheck(stated: stated)
                    updated.add(samples: chunk.samples, start: chunk.start)
                    let changed = check?.real != nil && check?.real != updated.real
                    check = updated
                    await onSound(
                        Sound(
                            peak: chunk.peak,
                            seconds: Double(chunk.samples) / (updated.real ?? stated),
                            rate: updated.real, channels: Int(chunk.buffer.format.channelCount)))
                    if changed { return }
                    waiting.append(chunk)
                    guard let rate = updated.real else { continue }
                    for sound in waiting { try feeder.feed(sound, at: rate) }
                    waiting = []
                }
                for sound in waiting { try feeder.feed(sound, at: sound.buffer.format.sampleRate) }
            }
            group.addTask {
                // Finishing is what makes the results end and delivers the last words.
                if let end = try await analyzer.analyzeSequence(inputs) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
            }
            // `waitForAll()` would hide a failure until the call ends.
            do {
                for try await _ in group {}
            } catch {
                // Ends the results, which may otherwise keep waiting.
                await analyzer.cancelAndFinishNow()
                throw error
            }
        }
    }

    /// One update per part of a finished result, because one result can cover several sentences and
    /// the pauses between them. The range of the whole result also covers the silence before it,
    /// which would sort an answer ahead of the question, so the word times are used instead.
    private static func updates(from result: SpeechTranscriber.Result) -> [Update] {
        let text = String(result.text.characters)
        guard result.isFinal else {
            return [Update(start: result.range.start.seconds, text: text, isFinal: false)]
        }
        var end = result.range.start.seconds
        let words = result.text.runs.map { run in
            // A word without its own time directly follows the previous one.
            let start = run.audioTimeRange?.start.seconds ?? end
            end = run.audioTimeRange?.end.seconds ?? end
            return TimedWord(
                text: String(result.text[run.range].characters), start: start, end: end)
        }
        let parts = PauseSplit(words).parts
        guard !parts.isEmpty else { return [Update(start: end, text: text, isFinal: true)] }
        return parts.map { Update(start: $0.start, text: $0.text, isFinal: true) }
    }
}

/// Hands captured sound to speech recognition, with the time it was spoken.
private struct Feeder {
    let setup: SpeechPipeline.Setup
    let origin: Double
    let inputs: AsyncStream<AnalyzerInput>.Continuation
    private var converter: SpeechFormatConverter?
    private var timeline = SoundTimeline()
    private var start: Double?

    init(
        setup: SpeechPipeline.Setup, origin: Double,
        inputs: AsyncStream<AnalyzerInput>.Continuation
    ) {
        self.setup = setup
        self.origin = origin
        self.inputs = inputs
    }

    mutating func feed(_ chunk: CapturedAudio, at rate: Double) throws {
        guard let mono = chunk.mono(at: rate) else { throw SpeechError.formatUnavailable }
        if converter?.source != mono.format {
            converter = try SpeechFormatConverter(from: mono.format, to: setup.format)
        }
        let time = max(0, chunk.start - origin)
        start = timeline.add(start: time, seconds: Double(chunk.samples) / rate) ?? start
        guard let buffer = try converter?.convert(mono) else { return }
        inputs.yield(
            AnalyzerInput(
                buffer: buffer,
                bufferStartTime: start.map { CMTime(seconds: $0, preferredTimescale: 48000) }))
        start = nil
    }
}

/// Resamples captured sound for speech recognition.
private struct SpeechFormatConverter {
    let source: AVAudioFormat
    private let target: AVAudioFormat
    private let converter: AVAudioConverter

    init(from source: AVAudioFormat, to target: AVAudioFormat) throws {
        guard let converter = AVAudioConverter(from: source, to: target) else {
            throw SpeechError.formatUnavailable
        }
        self.source = source
        self.target = target
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else {
            throw SpeechError.formatUnavailable
        }
        // The converter calls this block synchronously, before `convert` returns.
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        if let failure { throw failure }
        return output.frameLength > 0 ? output : nil
    }
}
