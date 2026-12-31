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

    /// Why recognition ended.
    enum Ending: Sendable {
        case soundEnded
        /// The capture has to be opened again.
        case rateChanged(from: Double, to: Double)
        /// Recognition has to start again with this intake and the same sound.
        case textCleared(SoundIntake)

        var isTextCleared: Bool {
            if case .textCleared = self { true } else { false }
        }
    }

    /// Runs until `audio` ends and its last words are recognized, or until it has to start again.
    /// - Parameters:
    ///   - origin: When listening started, on `HostClock`.
    ///   - onSound: Returns false once the text was cleared. The recognizer still knows the words
    ///     of an unfinished sentence and would send them again, so only a new one may go on.
    static func run(
        _ setup: Setup, audio: AsyncStream<CapturedAudio>, origin: Double,
        intake: SoundIntake, onSound: @escaping @Sendable (Sound) async -> Bool,
        onUpdate: @escaping @Sendable (Update) async -> Void
    ) async throws -> Ending {
        let transcriber = Setup.transcriber(for: setup.locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)

        return try await withThrowingTaskGroup(of: Ending?.self) { group in
            group.addTask {
                for try await result in transcriber.results {
                    for update in updates(from: result) { await onUpdate(update) }
                }
                return nil
            }
            group.addTask {
                defer { inputBuilder.finish() }
                var feeder = Feeder(setup: setup, origin: origin, inputs: inputBuilder)
                var intake = intake
                for await chunk in audio {
                    let rateBefore = intake.rate
                    let sound = intake.add(chunk)
                    guard await onSound(sound) else { return .textCleared(intake) }
                    if let rateBefore, let rate = intake.rate, rate != rateBefore {
                        return .rateChanged(from: rateBefore, to: rate)
                    }
                    guard let rate = intake.rate else { continue }
                    for sound in intake.takeWaiting() { try feeder.feed(sound, at: rate) }
                }
                for sound in intake.takeWaiting() {
                    try feeder.feed(sound, at: intake.rate ?? sound.buffer.format.sampleRate)
                }
                return .soundEnded
            }
            group.addTask {
                // Finishing is what makes the results end and delivers the last words.
                if let end = try await analyzer.analyzeSequence(inputs) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                return nil
            }
            // `waitForAll()` would hide a failure until the call ends.
            var ending = Ending.soundEnded
            do {
                for try await result in group {
                    guard let result else { continue }
                    ending = result
                    if case .textCleared = result {
                        // Nobody wants the last words, so there is no need to wait for them.
                        await analyzer.cancelAndFinishNow()
                        group.cancelAll()
                        break
                    }
                }
            } catch {
                // Ends the results, which may otherwise keep waiting.
                await analyzer.cancelAndFinishNow()
                throw error
            }
            return ending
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

/// Holds sound back until its real rate is known, so that none of it is lost or garbled.
struct SoundIntake: Sendable {
    /// Sound captured before this time on `HostClock` is dropped.
    var notBefore = -Double.infinity
    /// See `RateCheck` for both.
    var doubtedRates: [Double] = []
    var expectedRate: Double?

    private var stamps = StampCheck(openedAt: HostClock.now)
    private var check: RateCheck?
    private var waiting: [CapturedAudio] = []
    private var waitingSince: Double?
    /// With unusable time stamps the rate stays unknown. Better to go on than to stay silent.
    private static let longestWait = 3.0

    /// The rate sound arrives at. Nil while that is still being measured.
    var rate: Double? { check?.real }

    mutating func add(_ chunk: CapturedAudio) -> SpeechPipeline.Sound {
        let stated = chunk.buffer.format.sampleRate
        var chunk = chunk
        chunk.start = stamps.start(
            stamp: chunk.start, arrival: chunk.arrival, seconds: Double(chunk.samples) / stated)
        var check =
            check ?? RateCheck(stated: stated, doubted: doubtedRates, expected: expectedRate)
        check.add(samples: chunk.samples, start: chunk.start)
        let since = waitingSince ?? HostClock.now
        waitingSince = since
        if HostClock.now - since >= Self.longestWait { check.stopWaiting() }
        self.check = check
        waiting.append(chunk)
        return SpeechPipeline.Sound(
            peak: chunk.peak, seconds: Double(chunk.samples) / (check.real ?? stated),
            rate: check.real, channels: Int(chunk.buffer.format.channelCount))
    }

    mutating func takeWaiting() -> [CapturedAudio] {
        defer { waiting = [] }
        return waiting.filter { $0.start >= notBefore }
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
