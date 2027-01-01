/// Whether the calling app is currently using the microphone and playing audio.
public struct CallActivity: Equatable, Sendable {
    public var usesMicrophone: Bool
    public var playsAudio: Bool

    public init(usesMicrophone: Bool, playsAudio: Bool) {
        self.usesMicrophone = usesMicrophone
        self.playsAudio = playsAudio
    }

    public static let none = CallActivity(usesMicrophone: false, playsAudio: false)
}

/// Turns periodic activity samples into the start and end of a call.
///
/// A call starts when the microphone comes on, so an incoming ringtone does not count. It ends only
/// after both directions have been quiet for `endGrace`, so muting the microphone does not end it.
public struct CallTracker: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case countdown(startedAt: Duration)
        case listening
        /// The user chose to keep CallCue out of this call, or out of one that may be going on.
        case skipped
    }

    public enum Event: Equatable, Sendable {
        case callDetected
        case listeningStarted
        case callEnded(wasListening: Bool)
        /// Nothing has shown for too long that a call is going on. It now counts as skipped. After
        /// listening by hand it does not, so that the next call is detected as usual.
        case callLost(wasManual: Bool)
    }

    public private(set) var phase: Phase = .idle

    private let countdown: Duration
    private let endGrace: Duration
    private let unknownLimit: Duration
    /// When a check last saw activity or could not tell.
    private var lastActive: Duration = .zero
    /// When a check last saw activity, or when the user started listening by hand.
    private var lastSeen: Duration = .zero
    private var lastCheckFailed = false
    /// Whether the last check saw activity or could not tell.
    private var mayBeInCall = false
    /// Set while skipping a call that detection has not seen for itself.
    private var isUnconfirmed = false
    /// Set while the user listens by hand, so that detection only watches for the end of the call.
    private var isManual = false

    public init(
        countdown: Duration = .seconds(3), endGrace: Duration = .seconds(2),
        unknownLimit: Duration = .seconds(30)
    ) {
        self.countdown = countdown
        self.endGrace = endGrace
        self.unknownLimit = unknownLimit
    }

    /// - Parameter now: Time on any monotonic clock, consistent between calls.
    public mutating func update(_ activity: CallActivity, now: Duration) -> Event? {
        mayBeInCall = activity.usesMicrophone || activity.playsAudio
        if mayBeInCall {
            lastActive = now
            lastSeen = now
            isUnconfirmed = false
        }
        // The call may have ended unseen. Start over, with a full countdown to decline in.
        if lastCheckFailed, case .countdown = phase { phase = .idle }
        lastCheckFailed = false

        if phase == .idle {
            guard activity.usesMicrophone else { return endManual(now: now) }
            phase = isManual ? .skipped : .countdown(startedAt: now)
            return .callDetected
        }

        if now - lastActive >= endGrace {
            let wasListening = phase == .listening
            phase = .idle
            if isUnconfirmed {
                isUnconfirmed = false
                return nil
            }
            isManual = false
            return .callEnded(wasListening: wasListening)
        }

        // Without activity the call may already be over, so wait until it is seen again.
        if case .countdown(let startedAt) = phase, mayBeInCall, now - startedAt >= countdown {
            phase = .listening
            return .listeningStarted
        }
        return nil
    }

    /// Call instead of `update` when the activity could not be read. Not knowing is not silence, so
    /// it must not end a call. But a hang-up could be missed, so listening does not go on for long.
    public mutating func activityUnknown(now: Duration) -> Event? {
        mayBeInCall = true
        lastActive = now
        lastCheckFailed = true
        guard now - lastSeen >= unknownLimit else { return nil }
        switch phase {
        case .countdown, .listening:
            phase = .skipped
            return .callLost(wasManual: false)
        case .idle, .skipped: return endManual(now: now)
        }
    }

    /// Ends listening by hand once no call has shown for too long.
    private mutating func endManual(now: Duration) -> Event? {
        guard isManual, now - lastSeen >= unknownLimit else { return nil }
        isManual = false
        phase = .idle
        return .callLost(wasManual: true)
    }

    /// Leaves the current call, or the next one, to the user who listens by hand.
    public mutating func startManually(now: Duration) {
        isManual = true
        lastSeen = now
        // Otherwise a countdown with failing checks would start over and miss the end of the call.
        skipCurrentCall()
    }

    /// Keeps CallCue out after the user stopped listening by hand, until any call has ended. Unlike
    /// `skipCurrentCall()` it also covers a call that detection has missed so far.
    public mutating func skipAfterManualStop() {
        isManual = false
        if phase == .idle {
            guard mayBeInCall else { return }
            isUnconfirmed = true
        }
        phase = .skipped
    }

    /// Keeps CallCue out of the current call, whether it is counting down or already listening.
    public mutating func skipCurrentCall() {
        guard phase != .idle else { return }
        phase = .skipped
    }
}
