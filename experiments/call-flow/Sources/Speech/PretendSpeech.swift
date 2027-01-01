import AVFAudio
import CoreMedia
import Foundation
import PretendClock

// Stands in for Apple's Speech framework, only as far as CallCue uses it. It does what was seen of
// the real one: a result repeats the whole unfinished sentence, a pause finishes it, and the last
// words arrive a moment after the sound has ended.

/// A word is a number that the pretend microphone hides in the loudness of the sound.
public enum PretendWord {
    /// How a word is written. The pictures of the pages need something to read.
    nonisolated(unsafe) public static var text: (Int) -> String = { "<\($0)>" }
    public static func loudness(of number: Int) -> Float { 0.2 + Float(number) / 1_000_000 }
    static func number(in loudness: Float) -> Int? {
        loudness > 0.1 ? Int(((loudness - 0.2) * 1_000_000).rounded()) : nil
    }
}

public struct TimeRange: Sendable {
    public let start: CMTime
    public let end: CMTime
    init(_ start: Double, _ end: Double) {
        self.start = CMTime(seconds: start, preferredTimescale: 48000)
        self.end = CMTime(seconds: end, preferredTimescale: 48000)
    }
}

public struct SpokenText: Sendable {
    public struct Run: Sendable {
        public let audioTimeRange: TimeRange?
        public let range: Range<Int>
    }
    fileprivate let words: ArraySlice<(number: Int, start: Double)>
    public var characters: String { words.map { PretendWord.text($0.number) }.joined() }
    public var runs: [Run] {
        words.indices.map {
            let start = words[$0].start
            return Run(audioTimeRange: TimeRange(start, start + 0.3), range: $0..<$0 + 1)
        }
    }
    public subscript(range: Range<Int>) -> SpokenText { SpokenText(words: words[range]) }
}

public struct AnalyzerInput: @unchecked Sendable {
    fileprivate let buffer: AVAudioPCMBuffer
    fileprivate let start: CMTime?
    public init(buffer: AVAudioPCMBuffer, bufferStartTime: CMTime? = nil) {
        self.buffer = buffer
        start = bufferStartTime
    }
}

public final class SpeechTranscriber: Sendable {
    public enum Attribute: Sendable { case audioTimeRange }
    public struct Preset: Sendable {
        public var attributeOptions: Set<Attribute> = []
        public static let progressiveTranscription = Preset()
    }
    public struct Result: Sendable {
        public let text: SpokenText
        public let isFinal: Bool
        public let range: TimeRange
    }
    public let results: AsyncThrowingStream<Result, any Error>
    fileprivate let output: AsyncThrowingStream<Result, any Error>.Continuation
    public init(locale: Locale, preset: Preset) {
        (results, output) = AsyncThrowingStream.makeStream()
    }
    public static func supportedLocale(equivalentTo locale: Locale) async -> Locale? { locale }
}

public struct AssetRequest: Sendable { public func downloadAndInstall() async throws {} }
public enum AssetInventory {
    public static func assetInstallationRequest(supporting: [SpeechTranscriber]) async throws
        -> AssetRequest?
    { nil }
}

public actor SpeechAnalyzer {
    private let output: AsyncThrowingStream<SpeechTranscriber.Result, any Error>.Continuation
    private var sentence: ArraySlice<(number: Int, start: Double)> = []
    private var position = 0.0
    private var quietChunks = 0
    private var isCancelled = false

    public init(modules: [SpeechTranscriber]) { output = modules[0].output }
    public static func bestAvailableAudioFormat(compatibleWith: [SpeechTranscriber]) async
        -> AVAudioFormat?
    { AVAudioFormat(standardFormatWithSampleRate: 1000, channels: 1) }

    public func analyzeSequence(_ inputs: AsyncStream<AnalyzerInput>) async throws -> CMTime? {
        var hasSound = false
        for await input in inputs {
            if isCancelled { throw CancellationError() }
            hasSound = true
            if let start = input.start { position = start.seconds }
            hear(input.buffer)
            position += Double(input.buffer.frameLength) / 1000
        }
        return hasSound ? CMTime(seconds: position, preferredTimescale: 48000) : nil
    }

    private func hear(_ buffer: AVAudioPCMBuffer) {
        let middle = buffer.floatChannelData![0][Int(buffer.frameLength) / 2]
        guard let number = PretendWord.number(in: middle) else {
            quietChunks += 1
            if quietChunks == 5 { send(isFinal: true) }
            return
        }
        quietChunks = 0
        guard sentence.last?.number != number else { return }
        sentence.append((number, position))
        if sentence.count.isMultiple(of: 2) { send(isFinal: false) }
    }

    private func send(isFinal: Bool) {
        guard let first = sentence.first, !isCancelled else { return }
        output.yield(
            .init(
                text: SpokenText(words: sentence), isFinal: isFinal,
                range: TimeRange(first.start, position)))
        if isFinal { sentence = [] }
    }

    public func finalizeAndFinish(through end: CMTime) async throws {
        try? await PretendClock.sleep(0.3)
        send(isFinal: true)
        output.finish()
    }

    public func cancelAndFinishNow() async {
        isCancelled = true
        output.finish()
    }
}
