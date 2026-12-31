import Foundation

/// A word or punctuation mark with the time speech recognition gives it.
public struct TimedWord: Sendable {
    public let text: String
    public let start: Double
    public let end: Double

    public init(text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Splits one recognized result where the speaker paused, so that a reply spoken in the pause can be
/// listed between the parts.
///
/// The word times never leave a gap. A pause is counted as part of the punctuation, of the word
/// after it, or of both, so it only shows as a word that takes far too long to say.
public struct PauseSplit: Sendable {
    public struct Part: Equatable, Sendable {
        /// When its first word was spoken.
        public fileprivate(set) var start: Double
        public fileprivate(set) var text: String
    }

    /// In synthetic speech, commas took up to 0.66 seconds. A short reply needs a little more.
    private static let shortestPause = 0.7
    /// More than one written character takes, even in slow speech and for digits such as "850".
    private static let longestCharacter = 0.4

    public private(set) var parts: [Part] = []

    public init(_ words: [TimedWord]) {
        let everything = words.map { Self.spoken($0.text) }.joined()
        let wordStarts = Self.wordStarts(in: everything)
        var offset = 0
        var pause = 0.0
        var punctuation = ""
        var before = ""
        for word in words {
            let spoken = Self.spoken(word.text)
            let duration = word.end - word.start
            guard !spoken.isEmpty else {
                pause += duration
                punctuation += word.text
                append(word.text, start: word.start)
                continue
            }
            let speaking = min(duration, Double(spoken.count) * Self.longestCharacter)
            // Punctuation can share a word with a number, as in "850，". The pause then follows it.
            let lastCharacter = word.text.last { !$0.isWhitespace }
            let endsInPunctuation = lastCharacter?.isPunctuation == true
            if !endsInPunctuation { pause += duration - speaking }

            let start = endsInPunctuation ? word.start : word.end - speaking
            if before.isEmpty {
                // Leading punctuation has no time of its own worth keeping.
                parts = [Part(start: start, text: parts.first?.text ?? "")]
            } else if pause >= Self.shortestPause, wordStarts.contains(offset),
                punctuation.contains(where: { "？?！!".contains($0) })
                    || !Self.isInsideNumber(
                        before: before, after: String(everything.dropFirst(offset)))
            {
                parts.append(Part(start: start, text: ""))
            }
            append(word.text, start: start)
            before += spoken
            offset += spoken.count
            pause = endsInPunctuation ? duration - speaking : 0
            punctuation = endsInPunctuation ? word.text : ""
        }
    }

    private mutating func append(_ text: String, start: Double) {
        if parts.isEmpty { parts = [Part(start: start, text: "")] }
        parts[parts.count - 1].text += text
    }

    private static func spoken(_ text: String) -> String {
        text.filter { !$0.isWhitespace && !$0.isPunctuation }
    }

    /// Someone who hesitates inside a word, such as "禮拜…五", has not finished the sentence.
    private static func wordStarts(in text: String) -> Set<Int> {
        var starts: Set<Int> = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { _, range, _, _ in
            starts.insert(text.distance(from: text.startIndex, to: range.lowerBound))
        }
        return starts
    }

    /// Whether a number goes on after the pause, as in "12 月…25 號", "0912…345678" or "7:00…半".
    /// The day in "禮拜五…7:00" is not part of the time after it.
    private static func isInsideNumber(before: String, after: String) -> Bool {
        before.contains(/(^|[^拜期週])[0-9零一二三四五六七八九十][年月點百千萬億]?$/)
            && after.contains(
                /^([0-9年月日號點分百千萬億塊元半]|[一二三四五六七八九十]+[月日號點分])/)
    }
}
