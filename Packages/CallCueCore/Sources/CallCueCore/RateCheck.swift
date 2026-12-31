/// Finds the sample rate at which sound really arrives, by counting samples against the clock.
///
/// With some headsets a device states one rate and delivers another. The sound then plays too fast
/// or too slow and turns into nonsense, without any error.
public struct RateCheck: Sendable {
    /// The rate the device states.
    public let stated: Double
    /// The rate sound arrives at. Nil until enough sound has arrived to tell.
    public private(set) var real: Double?

    private static let common: [Double] = [
        8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000,
    ]
    /// Long enough for small timing errors not to matter.
    private let windowLength = 1.0
    /// Two common rates are never closer than 8%.
    private let tolerance = 0.02
    /// Windows without a clear answer before the stated rate is taken as it is.
    private let patience = 3

    private var windowStart: Double?
    private var samples = 0
    private var windows = 0
    private var suspect: Double?

    public init(stated: Double) {
        self.stated = stated
    }

    /// - Parameters:
    ///   - samples: How many samples per channel this chunk holds.
    ///   - start: When its first sample was captured, in seconds.
    public mutating func add(samples count: Int, start: Double) {
        guard let windowStart else {
            windowStart = start
            samples = count
            return
        }
        let elapsed = start - windowStart
        if elapsed >= windowLength {
            judge(measured: Double(samples) / elapsed)
            self.windowStart = start
            samples = 0
        }
        samples += count
    }

    /// Missing sound also lowers the measured rate. So another rate counts only when it is a common
    /// one and shows twice in a row.
    private mutating func judge(measured: Double) {
        windows += 1
        let match = ([stated] + Self.common).first { abs(measured / $0 - 1) < tolerance }
        if let match, match == stated || match == suspect { real = match }
        suspect = match
        if real == nil, windows >= patience { real = stated }
    }
}
