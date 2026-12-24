/// Notices when a source that should carry sound has delivered only silence.
///
/// macOS reports no error when system audio recording is not allowed. The samples are simply zero.
public struct SignalWatch: Sendable {
    public private(set) var hasHeardSound = false

    private let patience: Double
    private var silentSeconds = 0.0

    /// - Parameter patience: Seconds of silence to accept before `looksDead` turns true.
    public init(patience: Double = 10) {
        self.patience = patience
    }

    public var looksDead: Bool { !hasHeardSound && silentSeconds >= patience }

    public mutating func add(peak: Float, seconds: Double) {
        if peak > 0.0001 {
            hasHeardSound = true
        } else if !hasHeardSound {
            silentSeconds += seconds
        }
    }
}
