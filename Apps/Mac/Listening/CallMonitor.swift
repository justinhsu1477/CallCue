import CallCueCore
import Foundation
import OSLog
import Observation

/// Watches for a call and decides when to listen to it.
@MainActor
@Observable
final class CallMonitor {
    let session: ListeningSession
    private(set) var phase: CallTracker.Phase = .idle {
        didSet { if phase != .listening { isAskingToDecline = false } }
    }
    /// Set while the user is asked whether to delete the words of this call.
    private(set) var isAskingToDecline = false
    /// Whether listening to the current call ended before the call did, with its words kept.
    var isStopped: Bool { phase == .skipped && stoppedCurrentCall }
    /// Why calls cannot be detected right now.
    private(set) var problem: String?
    /// Why listening ended without the user or a hang-up. Stays until the next call.
    private(set) var stopReason: String?
    private(set) var devices = AudioDevices()
    /// Called once per call, when its countdown begins, so that the user sees the call in time.
    @ObservationIgnored var onCountdown: () -> Void = {}

    private let processes: SourceProcesses
    private let logger = Logger(subsystem: "CallCue", category: "calls")
    private let clock = ContinuousClock()
    private let startedAt = ContinuousClock.now
    private var tracker = CallTracker()
    /// Set while the user is listening by hand, so call detection does not start or restart it.
    private var isManual = false
    /// Stays set after that call, until the next one is detected.
    private var stoppedCurrentCall = false

    init(source: CallSource) {
        processes = SourceProcesses(source: source)
        session = ListeningSession(processes: processes)
    }

    /// Checks for a call twice a second until the task is cancelled.
    func watchForCalls() async {
        while !Task.isCancelled {
            checkForCall()
            logLineStates()
            let current = AudioDevices.current()
            if current != devices { devices = current }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Shows afterwards which process carried the call and when each one started and stopped.
    private func logLineStates() {
        let before = processes.lineStates
        processes.readLineStates()
        for (name, now) in processes.lineStates where now != before[name] {
            logger.notice(
                "\(name, privacy: .public): microphone \(now.usesMicrophone), sound \(now.playsAudio)"
            )
        }
        for name in before.keys where processes.lineStates[name] == nil {
            logger.notice("\(name, privacy: .public): gone")
        }
    }

    private func checkForCall() {
        let now = clock.now - startedAt
        let wasIdle = phase == .idle
        do {
            let event = tracker.update(try processes.activity(), now: now)
            // The user is in charge of this call. Skipping it keeps detection from starting again
            // after a manual stop, while its end is still noticed.
            if isManual { tracker.skipCurrentCall() }
            phase = tracker.phase
            if problem != nil { logger.notice("Calls can be detected again") }
            problem = nil
            if let event { handle(event) }
            // A failed check starts the countdown over without an idle phase. That is most likely the
            // same call, though it may have ended unseen while the checks failed.
            if wasIdle, case .countdown = phase { onCountdown() }
        } catch {
            let event = tracker.activityUnknown(now: now)
            phase = tracker.phase
            if problem == nil {
                logger.error("Cannot detect calls: \(error.logDescription, privacy: .public)")
            }
            problem = "無法偵測通話：\(error.localizedDescription)"
            if let event { handle(event) }
        }
    }

    /// Declines the call at once, or asks first when that would delete words from it.
    func declineCurrentCall() {
        if phase == .listening, !session.transcript.isEmpty {
            isAskingToDecline = true
        } else {
            skipCurrentCall()
        }
    }

    func keepListening() {
        isAskingToDecline = false
    }

    /// Keeps CallCue out of the rest of the call and deletes what was heard of it.
    func skipCurrentCall() {
        // The call may have ended just before the click. Its words stay then.
        guard phase != .idle, phase != .skipped else { return }
        logger.notice("Call declined by the user")
        // During the countdown nothing was heard yet. Any words are from a call before.
        let wasHeard = phase == .listening
        tracker.skipCurrentCall()
        phase = tracker.phase
        if wasHeard { session.discard() }
    }

    func startManually() {
        logger.notice("Started by the user")
        isManual = true
        stopReason = nil
        let inSameCall = isStopped
        // Otherwise a countdown with failing checks would start over and miss the end of the call.
        tracker.skipCurrentCall()
        phase = tracker.phase
        session.start(inSameCall: inSameCall)
    }

    /// Stops listening to the current call and keeps its words, however listening began.
    func stopListening() {
        // A call may have begun since the last check. It has to be seen before manual mode ends.
        checkForCall()
        tracker.skipAfterManualStop()
        phase = tracker.phase
        isManual = false
        stoppedCurrentCall = true
        session.stop(because: .stoppedByUser)
    }

    private func handle(_ event: CallTracker.Event) {
        switch event {
        case .callDetected:
            logger.notice("Call detected")
            stoppedCurrentCall = false
            stopReason = nil
        case .listeningStarted:
            session.start()
        case .callLost:
            logger.error("Call state unknown for too long")
            stopReason = "太久無法確認通話是不是還在，所以不再聽這通。"
            // A call lost during its countdown has no words to go on from.
            stoppedCurrentCall = session.isListening
            session.stop(because: .callUnconfirmed)
        case .callEnded(let wasListening):
            logger.notice("Call ended, was listening: \(wasListening)")
            // Also ends manual listening, so the microphone does not stay on after a call.
            isManual = false
            session.stop(because: .callEnded)
        }
    }
}
