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
    public mutating func add(_ line: Line, isFinal: Bool) {
        guard isFinal else {
            inProgress[line.speaker] = line.text
            return
        }
        inProgress[line.speaker] = nil
        guard line.text.contains(where: { !$0.isWhitespace }) else { return }
        let index = lines.lastIndex { $0.start <= line.start }.map { $0 + 1 } ?? 0
        lines.insert(line, at: index)
    }
}
