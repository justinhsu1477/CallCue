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
    private(set) var problem: String?

    private let source: CallSource
    private let logger = Logger(subsystem: "CallCue", category: "calls")
    private let clock = ContinuousClock()
    private let startedAt = ContinuousClock.now
    private var tracker = CallTracker()
    /// Set while the user is listening by hand, so call detection does not start or restart it.
    private var isManual = false

    init(source: CallSource) {
        self.source = source
        session = ListeningSession(source: source)
    }

    /// Checks for a call twice a second until the task is cancelled.
    func watchForCalls() async {
        while !Task.isCancelled {
            checkForCall()
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func checkForCall() {
        let now = clock.now - startedAt
        do {
            let event = tracker.update(try source.activity(), now: now)
            // The user is in charge of this call. Skipping it keeps detection from starting again
            // after a manual stop, while its end is still noticed.
            if isManual { tracker.skipCurrentCall() }
            phase = tracker.phase
            problem = nil
            if let event { handle(event) }
        } catch {
            tracker.activityUnknown(now: now)
            problem = "無法偵測通話：\(error.localizedDescription)"
        }
    }

    func skipCurrentCall() {
        tracker.skipCurrentCall()
        phase = tracker.phase
        session.discard()
    }

    func startManually() {
        isManual = true
        session.start()
    }

    func stopManually() {
        // A call may have begun since the last check. It has to be seen before manual mode ends.
        checkForCall()
        tracker.skipAfterManualStop()
        phase = tracker.phase
        isManual = false
        session.stop()
    }

    private func handle(_ event: CallTracker.Event) {
        switch event {
        case .callDetected:
            logger.info("Call detected")
        case .listeningStarted:
            session.start()
        case .callEnded(let wasListening):
            logger.info("Call ended, was listening: \(wasListening)")
            // Also ends manual listening, so the microphone does not stay on after a call.
            isManual = false
            session.stop()
        }
    }
}
