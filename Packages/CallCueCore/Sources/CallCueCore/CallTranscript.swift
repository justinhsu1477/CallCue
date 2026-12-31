/// The words of a call that may have been interrupted, held in memory only.
///
/// Every start of listening counts time from zero again, so each keeps its own part.
public struct CallTranscript: Sendable {
    public struct Part: Identifiable, Sendable {
        /// The run of listening it belongs to.
        public let id: Int
        public fileprivate(set) var transcript = Transcript()
    }

    /// A gap this short is more likely an interruption than a new call.
    private static let longestGap = 60.0

    public private(set) var parts: [Part] = []
    private var endedAt: Double?

    public init() {}

    public var isEmpty: Bool { parts.allSatisfy(\.transcript.isEmpty) }

    /// Begins a new part. The earlier ones stay when listening ended only a moment ago.
    /// - Parameter now: Seconds on any monotonic clock, the same one as in `end`.
    public mutating func start(_ id: Int, at now: Double) {
        if let endedAt, now - endedAt > Self.longestGap { parts = [] }
        endedAt = nil
        parts.append(Part(id: id))
    }

    public mutating func end(at now: Double) {
        endedAt = now
    }

    /// The last words can arrive after listening ended. Those of a forgotten part are dropped.
    public mutating func add(_ line: Transcript.Line, isFinal: Bool, to id: Int) {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        parts[index].transcript.add(line, isFinal: isFinal)
    }

    /// Forgets all words. Only a part still being listened to takes new ones.
    public mutating func clear() {
        parts = endedAt == nil ? parts.suffix(1).map { Part(id: $0.id) } : []
    }
}
