/// Places one speaker's chunks of sound on the clock shared by both speakers.
///
/// Measured times wobble slightly, and speech recognition rejects sound that overlaps. So a chunk
/// counts as following the previous one unless sound is clearly missing between them.
public struct SoundTimeline: Sendable {
    private let tolerance = 0.1
    private var end: Double?

    public init() {}

    /// - Returns: The start to give this chunk, or nil when it continues the previous one.
    public mutating func add(start: Double, seconds: Double) -> Double? {
        if let end, start - end < tolerance {
            self.end = end + seconds
            return nil
        }
        end = start + seconds
        return start
    }
}
