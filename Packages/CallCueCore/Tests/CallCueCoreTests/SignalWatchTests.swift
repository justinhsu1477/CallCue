import Testing

@testable import CallCueCore

struct SignalWatchTests {
    @Test func flagsASourceThatWasNeverAudible() {
        var watch = SignalWatch(patience: 10)
        watch.add(peak: 0, seconds: 9)
        #expect(!watch.looksDead)
        watch.add(peak: 0, seconds: 1)
        #expect(watch.looksDead)
    }

    @Test func aPauseAfterRealSoundIsNormal() {
        var watch = SignalWatch(patience: 10)
        watch.add(peak: 0.2, seconds: 0.1)
        watch.add(peak: 0, seconds: 600)
        #expect(!watch.looksDead)
    }

    @Test func recoversWhenSoundFinallyArrives() {
        var watch = SignalWatch(patience: 10)
        watch.add(peak: 0, seconds: 20)
        watch.add(peak: 0.2, seconds: 0.1)
        #expect(!watch.looksDead)
    }
}
