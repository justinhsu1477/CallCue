/// Finds the sample rate at which sound really arrives, by counting samples against the clock.
///
/// With some headsets a device states one rate and delivers another. The sound then plays too fast
/// or too slow and turns into nonsense, without any error.
///
/// Lost sound also looks like a lower rate: 44100 is only 8% below 48000. So two measurements must
/// agree. The average over a few seconds hardly suffers from imprecise time stamps. The median of
/// short stretches ignores lost sound, because with another rate every stretch takes longer, but
/// with losses only a few do.
public struct RateCheck: Sendable {
    /// The rate the device states.
    public let stated: Double
    /// The rate sound arrives at. Nil until enough sound has arrived to tell.
    public private(set) var real: Double?

    /// Whether `real` was only assumed, because the time stamps did not allow an answer.
    private var isGuess = false
    /// Every rate that was given up for another one before, once for each time.
    private let doubted: [Double]
    private let expected: Double?

    private static let common: [Double] = [
        8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000,
    ]
    /// Seconds before the first answer.
    private let shortest = 1.0
    /// Seconds before a rate counts that could also be the stated one with sound missing.
    private let careful = 2.0
    /// Seconds to look back. An answer already given changes only after all of it.
    private let longest = 3.0
    /// Seconds between two looks at the measurements.
    private let interval = 0.25
    /// Long enough to even out time stamps, short enough to seldom contain lost sound.
    private let stretch = 0.05
    /// Two common rates are never closer than 8%.
    private let tolerance = 0.02
    /// A jump in time by more seconds than this says nothing about the rate.
    private let longestJump = 1.0

    /// When each recent chunk started, and how many samples came before it.
    private var chunks: [(start: Double, samples: Int)] = []
    private var samples = 0
    private var lastLook = -Double.infinity
    private var lastAverage = 0.0

    /// - Parameters:
    ///   - doubted: Every rate given up before. A rate that is measured again after it was given up
    ///     twice stays for good, so that false alarms cannot interrupt the sound again and again.
    ///     Once is not enough, because a rate can really change and change back.
    ///   - expected: The rate to assume when none can be measured, if not the stated one.
    public init(stated: Double, doubted: [Double] = [], expected: Double? = nil) {
        self.stated = stated
        self.doubted = doubted
        self.expected = expected
    }

    /// - Parameters:
    ///   - samples: How many samples per channel this chunk holds.
    ///   - start: When its first sample was captured, in seconds.
    public mutating func add(samples count: Int, start: Double) {
        if let last = chunks.last, abs(start - last.start) > longestJump {
            chunks = []
            lastLook = -.infinity
        }
        chunks.append((start, samples))
        samples += count
        guard start - lastLook >= interval else { return }
        lastLook = start
        // Keeps one chunk from before the window, so that the window is always full.
        let old = chunks.prefix { $0.start <= start - longest }.count
        if old > 1 { chunks.removeFirst(old - 1) }
        judge()
    }

    /// Assumes a rate when the time stamps did not allow an answer.
    public mutating func stopWaiting() {
        guard real == nil else { return }
        real = expected ?? stated
        isGuess = true
    }

    private mutating func judge() {
        if !isGuess, doubted.count(where: { $0 == real }) >= 2 { return }
        guard let first = chunks.first, let last = chunks.last else { return }
        let elapsed = last.start - first.start
        guard elapsed >= (real == nil ? shortest : longest) else { return }
        let average = Double(last.samples - first.samples) / elapsed
        let isSettled = Self.difference(lastAverage, average) < 0.015
        lastAverage = average
        guard let typical = typicalRate() else { return }
        let assumed = real ?? stated
        // A higher rate with sound missing can look like the stated one, so a first answer needs both.
        if Self.difference(average, assumed) < tolerance,
            real != nil || Self.difference(typical, assumed) < tolerance * 2
        {
            real = assumed
            isGuess = false
            return
        }
        if real == nil, Self.difference(typical, stated) < tolerance {
            real = stated
            return
        }
        guard
            let other = Self.common.first(where: { Self.difference(average, $0) < tolerance }),
            Self.difference(typical, other) < Self.difference(typical, assumed),
            Self.difference(typical, other) < 0.1,
            // Right after a change the average passes through rates in between.
            real == nil || isSettled,
            // A third more or less is too much for lost sound.
            elapsed >= careful || abs(other / assumed - 1) > 1.0 / 3
        else { return }
        real = other
    }

    /// The median rate of all short stretches.
    private func typicalRate() -> Double? {
        guard let first = chunks.first, let last = chunks.last, chunks.count > 2 else { return nil }
        let chunkLength = (last.start - first.start) / Double(chunks.count - 1)
        // At least three chunks, or one imprecise time stamp would weigh too much.
        let step = max(3, Int((stretch / chunkLength).rounded(.up)))
        guard chunks.count > step else { return nil }
        let secondsPerSample = zip(chunks, chunks.dropFirst(step))
            .map { ($1.start - $0.start) / Double($1.samples - $0.samples) }
            .sorted()
        let median = secondsPerSample[secondsPerSample.count / 2]
        return median > 0 ? 1 / median : nil
    }

    private static func difference(_ rate: Double, _ other: Double) -> Double {
        abs(rate / other - 1)
    }
}
