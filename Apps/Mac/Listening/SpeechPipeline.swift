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

    /// Runs until `audio` ends and its last words are recognized.
    /// - Parameter origin: When listening started, on `HostClock`.
    static func run(
        _ setup: Setup, audio: AsyncStream<CapturedAudio>, origin: Double,
        onLevel: @escaping @Sendable (_ peak: Float, _ seconds: Double) async -> Void,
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
                var converter: SpeechFormatConverter?
                var timeline = SoundTimeline()
                var start: Double?
                for await chunk in audio {
                    await onLevel(chunk.peak, chunk.seconds)
                    if converter?.source != chunk.buffer.format {
                        converter = try SpeechFormatConverter(
                            from: chunk.buffer.format, to: setup.format)
                    }
                    let time = max(0, chunk.start - origin)
                    start = timeline.add(start: time, seconds: chunk.seconds) ?? start
                    if let buffer = try converter?.convert(chunk.buffer) {
                        inputBuilder.yield(
                            AnalyzerInput(
                                buffer: buffer,
                                bufferStartTime: start.map {
                                    CMTime(seconds: $0, preferredTimescale: 48000)
                                }))
                        start = nil
                    }
                }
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
