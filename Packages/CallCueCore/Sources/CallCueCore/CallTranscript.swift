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
    private static let longestGap = Duration.seconds(60)

    public private(set) var parts: [Part] = []
    /// On a clock that keeps running while the Mac sleeps, or an old call would look recent.
    private var endedAt: ContinuousClock.Instant?

    public init() {}

    public var isEmpty: Bool { parts.allSatisfy(\.transcript.isEmpty) }

    /// Begins a new part. The earlier ones stay when listening ended only a moment ago, or when the
    /// call is known to be the same one.
    public mutating func start(
        _ id: Int, at now: ContinuousClock.Instant, inSameCall: Bool = false
    ) {
        if let endedAt, !inSameCall, now - endedAt > Self.longestGap { parts = [] }
        endedAt = nil
        parts.append(Part(id: id))
    }

    public mutating func end(at now: ContinuousClock.Instant) {
        endedAt = now
    }

    /// The last words can arrive after listening ended. Those of a forgotten part are dropped.
    public mutating func add(_ line: Transcript.Line, isFinal: Bool, to id: Int) {
        guard let index = parts.firstIndex(where: { $0.id == id }) else { return }
        parts[index].transcript.add(line, isFinal: isFinal)
    }

    /// Forgets all words. Only a part still being listened to takes new ones, and recognition has to
    /// start again for it, because an unfinished sentence would bring its old words back.
    public mutating func clear() {
        parts = endedAt == nil ? parts.suffix(1).map { Part(id: $0.id) } : []
    }
}
