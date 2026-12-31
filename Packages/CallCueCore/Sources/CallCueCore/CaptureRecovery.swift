/// Decides when one side's capture has failed and how long to wait before opening it again.
///
/// All times are seconds on one monotonic clock.
public struct CaptureRecovery: Sendable {
    /// A working capture delivers sound many times a second, even when nobody speaks.
    private let stallLimit = 3.0
    /// The first wait lets a device that was just plugged in or removed settle.
    private let delays = [1.0, 2, 4]
    /// A capture that lasted this long was fine, so its loss is not part of a series of failures.
    private let steadyAfter = 10.0

    private var openedAt: Double?
    private var failures = 0

    public init() {}

    public mutating func opened(at now: Double) {
        openedAt = now
    }

    /// - Parameter lastSound: When the current capture last delivered sound, if it ever did.
    public func isStalled(lastSound: Double?, now: Double) -> Bool {
        guard let openedAt else { return false }
        return now - max(openedAt, lastSound ?? openedAt) >= stallLimit
    }

    /// Call when a capture is lost or could not be opened.
    /// - Returns: Seconds to wait before opening it again. Grows while failures keep coming.
    public mutating func failed(at now: Double) -> Double {
        if let openedAt, now - openedAt >= steadyAfter { failures = 0 }
        openedAt = nil
        defer { failures += 1 }
        return delays[min(failures, delays.count - 1)]
    }
}
