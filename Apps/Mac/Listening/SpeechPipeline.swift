import AVFAudio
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
        /// Seconds since this speaker's sound began.
        let start: Double
        let text: String
        let isFinal: Bool
    }

    /// Runs until `audio` ends and its last words are recognized.
    static func run(
        audio: AsyncStream<CapturedAudio>,
        onLevel: @escaping @Sendable (_ peak: Float, _ seconds: Double) async -> Void,
        onUpdate: @escaping @Sendable (Update) async -> Void
    ) async throws {
        guard
            let locale = await SpeechTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: "zh_TW"))
        else { throw SpeechError.languageUnavailable }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(
            supporting: [transcriber])
        {
            try await request.downloadAndInstall()
        }
        guard
            let format = await SpeechAnalyzer.bestAvailableAudioFormat(
                compatibleWith: [transcriber])
        else { throw SpeechError.formatUnavailable }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, inputBuilder) = AsyncStream.makeStream(of: AnalyzerInput.self)

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await result in transcriber.results {
                    await onUpdate(
                        Update(
                            start: result.range.start.seconds,
                            text: String(result.text.characters),
                            isFinal: result.isFinal))
                }
            }
            group.addTask {
                defer { inputBuilder.finish() }
                var converter: SpeechFormatConverter?
                for await chunk in audio {
                    await onLevel(chunk.peak, chunk.seconds)
                    if converter?.source != chunk.buffer.format {
                        converter = try SpeechFormatConverter(
                            from: chunk.buffer.format, to: format)
                    }
                    if let input = try converter?.convert(chunk.buffer) {
                        inputBuilder.yield(input)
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

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AnalyzerInput? {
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
        return output.frameLength > 0 ? AnalyzerInput(buffer: output) : nil
    }
}
