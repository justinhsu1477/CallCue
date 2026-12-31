import CallCueCore
import Foundation
import OSLog
import Observation

/// Watches for a call and decides when to listen to it.
@MainActor
@Observable
final class CallMonitor {
    let session: ListeningSession
    private(set) var phase: CallTracker.Phase = .idle
    /// Why calls cannot be detected right now.
    private(set) var problem: String?
    /// Why listening ended without the user or a hang-up. Stays until the next call.
    private(set) var stopReason: String?
    private(set) var devices = AudioDevices()

    private let processes: SourceProcesses
    private let logger = Logger(subsystem: "CallCue", category: "calls")
    private let clock = ContinuousClock()
    private let startedAt = ContinuousClock.now
    private var tracker = CallTracker()
    /// Set while the user is listening by hand, so call detection does not start or restart it.
    private var isManual = false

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
        do {
            let event = tracker.update(try processes.activity(), now: now)
            // The user is in charge of this call. Skipping it keeps detection from starting again
            // after a manual stop, while its end is still noticed.
            if isManual { tracker.skipCurrentCall() }
            phase = tracker.phase
            if problem != nil { logger.notice("Calls can be detected again") }
            problem = nil
            if let event { handle(event) }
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

    func skipCurrentCall() {
        logger.notice("Call declined by the user")
        tracker.skipCurrentCall()
        phase = tracker.phase
        session.discard()
    }

    func startManually() {
        logger.notice("Started by the user")
        isManual = true
        stopReason = nil
        // Otherwise a countdown with failing checks would start over and miss the end of the call.
        tracker.skipCurrentCall()
        phase = tracker.phase
        session.start()
    }

    func stopManually() {
        // A call may have begun since the last check. It has to be seen before manual mode ends.
        checkForCall()
        tracker.skipAfterManualStop()
        phase = tracker.phase
        isManual = false
        session.stop(because: .stoppedByUser)
    }

    private func handle(_ event: CallTracker.Event) {
        switch event {
        case .callDetected:
            logger.notice("Call detected")
            stopReason = nil
        case .listeningStarted:
            session.start()
        case .callLost:
            logger.error("Call state unknown for too long")
            stopReason = "太久無法確認通話是不是還在，所以不再聽這通。"
            session.stop(because: .callUnconfirmed)
        case .callEnded(let wasListening):
            logger.notice("Call ended, was listening: \(wasListening)")
            // Also ends manual listening, so the microphone does not stay on after a call.
            isManual = false
            session.stop(because: .callEnded)
        }
    }
}
