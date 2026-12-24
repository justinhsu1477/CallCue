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
    private var tracker = CallTracker()
    /// Set when the user started listening by hand, so call detection leaves it alone.
    private var isManual = false

    init(source: CallSource) {
        self.source = source
        session = ListeningSession(source: source)
    }

    /// Checks for a call twice a second until the task is cancelled.
    func watchForCalls() async {
        let start = clock.now
        while !Task.isCancelled {
            if !isManual {
                do {
                    let event = tracker.update(try source.activity(), now: clock.now - start)
                    phase = tracker.phase
                    if let event { handle(event) }
                } catch {
                    problem = "無法偵測通話：\(error.localizedDescription)"
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func skipCurrentCall() {
        tracker.skipCurrentCall()
        phase = tracker.phase
        session.discard()
    }

    func startManually() {
        isManual = true
        startListening()
    }

    func stopManually() {
        isManual = false
        session.stop()
    }

    private func handle(_ event: CallTracker.Event) {
        switch event {
        case .callDetected:
            logger.info("Call detected")
        case .listeningStarted:
            startListening()
        case .callEnded(let wasListening):
            logger.info("Call ended, was listening: \(wasListening)")
            session.stop()
        }
    }

    private func startListening() {
        problem = nil
        session.start()
    }
}
