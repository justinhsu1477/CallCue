public enum Speaker: Hashable, Sendable, CaseIterable {
    case user
    case other
}

/// The words of one call, held in memory only.
public struct Transcript: Sendable {
    public struct Line: Equatable, Sendable {
        public let speaker: Speaker
        /// Seconds since listening started.
        public let start: Double
        public let text: String
        /// Whether it is a "嗯" said while the other person was in the middle of a sentence, so it is
        /// not taken as an answer. Only known after `withWholeSentences`.
        public fileprivate(set) var interrupts = false

        public init(speaker: Speaker, start: Double, text: String) {
            self.speaker = speaker
            self.start = start
            self.text = text
        }
    }

    /// Finished lines in the order they were spoken.
    public private(set) var lines: [Line] = []
    /// What each speaker is saying right now. It may still change.
    public private(set) var inProgress: [Speaker: String] = [:]

    public var isEmpty: Bool { lines.isEmpty && inProgress.isEmpty }

    public init() {}

    /// The two speakers are transcribed separately, so finished lines can arrive out of order.
    ///
    /// Every word passes here once, so this is where misheard words are corrected.
    public mutating func add(_ heard: Line, isFinal: Bool) {
        let line = Line(
            speaker: heard.speaker, start: heard.start, text: MisheardWords.corrected(heard.text))
        guard isFinal else {
            inProgress[line.speaker] = line.text
            return
        }
        inProgress[line.speaker] = nil
        // A pause can leave a "。" alone.
        guard line.text.contains(where: { !$0.isWhitespace && !$0.isPunctuation }) else { return }
        let index = lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
    }
}

extension Transcript {
    /// The same call with sentences that a pause cut into several lines put back together, for
    /// finding plans and the lines that matter. "禮拜五" and "晚上七點" only make sense as one line.
    ///
    /// A short "嗯" from the listener does not end a sentence. It is listed after it and `interrupts`.
    public var withWholeSentences: Transcript {
        var whole = Transcript()
        for line in lines {
            var last = whole.lines.count - 1
            while last > 0, whole.lines[last].speaker != line.speaker,
                whole.lines[last].isListening
            {
                last -= 1
            }
            if last >= 0, whole.lines[last].speaker == line.speaker,
                whole.lines[last].continues(with: line)
            {
                whole.lines[last] = Line(
                    speaker: line.speaker, start: whole.lines[last].start,
                    // Together they can form a date that neither held alone.
                    text: MisheardWords.corrected(whole.lines[last].text + " " + line.text))
                for listening in whole.lines.indices.dropFirst(last + 1) {
                    whole.lines[listening].interrupts = true
                }
            } else {
                whole.lines.append(line)
            }
        }
        return whole
    }
}

extension Transcript {
    /// The lines as the on-device model reads them, or only those at some positions. The numbers
    /// count from 1.
    public func numbered(_ positions: Range<Int>? = nil) -> String {
        (positions ?? lines.indices).map {
            "\($0 + 1). \(lines[$0].speaker == .user ? "我" : "對方")：\(lines[$0].text)"
        }.joined(separator: "\n")
    }
}

extension Transcript.Line {
    /// Long enough for one sentence. The quote is one line and must not become half a call.
    private static let sentenceLength = 40

    fileprivate var isListening: Bool {
        text.wholeMatch(of: /[嗯喔哦啊欸蛤，,。？?！!、\s]+/) != nil
    }

    fileprivate func continues(with next: Self) -> Bool {
        guard let end = text.last(where: { !$0.isWhitespace }) else { return false }
        // Recognition ends a sentence at "12月。" when the speaker pauses before "25號".
        let isDate =
            text.contains(/月[。]\s*$/) && next.text.prefixMatch(of: /\s*[0-9]{1,2}[號日]/) != nil
        return (isDate || !"。？！?!".contains(end)) && !isListening
            && text.count + next.text.count < Self.sentenceLength
    }
}
