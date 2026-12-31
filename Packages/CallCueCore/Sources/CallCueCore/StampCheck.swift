/// Replaces time stamps that cannot be right with the time the sound arrived.
///
/// Late sound is not enough to tell: when the Mac is busy, chunks can wait for seconds although
/// their time stamps are fine. All times are seconds on one monotonic clock.
public struct StampCheck: Sendable {
    /// Sound normally arrives within moments, so a stamp this close to its arrival is fine.
    private let usual = 5.0
    private let tolerance = 1.0
    private var lastStart: Double
    private var lastEnd: Double

    /// - Parameter openedAt: When the capture was opened. No sound can be much older.
    public init(openedAt: Double) {
        lastStart = openedAt - tolerance
        lastEnd = openedAt
    }

    /// - Parameters:
    ///   - stamp: When the chunk was captured, according to the device.
    ///   - arrival: The same, according to when it arrived.
    /// - Returns: When to take the chunk as captured.
    public mutating func start(stamp: Double, arrival: Double, seconds: Double) -> Double {
        // Later than the previous chunk, and not in the future.
        let isInLine = stamp > lastStart && stamp < max(lastEnd, arrival) + tolerance
        let start = isInLine || abs(stamp - arrival) < usual ? stamp : arrival
        lastStart = start
        lastEnd = start + seconds
        return start
    }
}
