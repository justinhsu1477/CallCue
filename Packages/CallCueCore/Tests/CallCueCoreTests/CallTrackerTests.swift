import Testing

@testable import CallCueCore

struct CallTrackerTests {
    private let talking = CallActivity(usesMicrophone: true, playsAudio: true)
    private let muted = CallActivity(usesMicrophone: false, playsAudio: true)

    /// A tracker that has been listening to a call since second 3.
    private func listeningTracker() -> CallTracker {
        var tracker = CallTracker()
        _ = tracker.update(talking, now: .seconds(0))
        _ = tracker.update(talking, now: .seconds(3))
        return tracker
    }

    @Test func startsListeningAfterTheCountdown() {
        var tracker = CallTracker()
        #expect(tracker.update(talking, now: .seconds(10)) == .callDetected)
        #expect(tracker.update(talking, now: .seconds(12)) == nil)
        #expect(tracker.update(talking, now: .seconds(13)) == .listeningStarted)
        #expect(tracker.phase == .listening)
    }

    @Test func ringtoneAloneIsNotACall() {
        var tracker = CallTracker()
        #expect(tracker.update(muted, now: .seconds(0)) == nil)
        #expect(tracker.phase == .idle)
    }

    @Test func mutingTheMicrophoneDoesNotEndTheCall() {
        var tracker = listeningTracker()
        #expect(tracker.update(muted, now: .seconds(60)) == nil)
        #expect(tracker.phase == .listening)
    }

    @Test func aShortGapDoesNotEndTheCall() {
        var tracker = listeningTracker()
        #expect(tracker.update(.none, now: .seconds(4)) == nil)
        #expect(tracker.update(talking, now: .seconds(4.5)) == nil)
        #expect(tracker.update(.none, now: .seconds(6)) == nil)
        #expect(tracker.phase == .listening)
    }

    @Test func endsOnceBothDirectionsStayQuiet() {
        var tracker = listeningTracker()
        #expect(tracker.update(.none, now: .seconds(5)) == .callEnded(wasListening: true))
        #expect(tracker.phase == .idle)
    }

    @Test func hangingUpDuringTheCountdownNeverListens() {
        var tracker = CallTracker(countdown: .seconds(3), endGrace: .seconds(1))
        _ = tracker.update(talking, now: .seconds(0))
        #expect(tracker.update(.none, now: .seconds(1)) == .callEnded(wasListening: false))
    }

    @Test func aSkippedCallStaysSkippedUntilItEnds() {
        var tracker = CallTracker()
        _ = tracker.update(talking, now: .seconds(0))
        tracker.skipCurrentCall()
        #expect(tracker.update(talking, now: .seconds(30)) == nil)
        #expect(tracker.phase == .skipped)
        #expect(tracker.update(.none, now: .seconds(32)) == .callEnded(wasListening: false))
        #expect(tracker.update(talking, now: .seconds(40)) == .callDetected)
    }

    @Test func skippingWithoutACallDoesNothing() {
        var tracker = CallTracker()
        tracker.skipCurrentCall()
        #expect(tracker.phase == .idle)
    }
}
