import Foundation

private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Four minutes in which calls come and go, LINE cannot be read, and the user presses whatever is
/// on the screen.
@MainActor
func playAtRandom(_ replay: Replay, seed: UInt64) async {
    var dice = Dice(state: seed)
    /// Tenths of a second, as in the stories.
    func some(_ range: ClosedRange<Int>) -> Double {
        Double(Int.random(in: range, using: &dice)) / 10
    }
    func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &dice) < share }
    var readableAgain = Double.infinity
    /// Users start by hand and then talk. They do not press something every few seconds.
    var leavesAloneUntil = 0.0
    while mac.now < 240 {
        var event = Event.headset
        var seconds = chance(0.05) ? some(600...700) : chance(0.3) ? some(10...35) : some(1...70)
        let call = mac.processes[PretendMac.lineCall]!
        switch Double.random(in: 0..<1, using: &dice) {
        case _ where mac.now >= readableAgain: (event, readableAgain) = (.findState, .infinity)
        case ..<0.45:
            guard mac.now >= leavesAloneUntil else { continue }
            event = replay.buttons.randomElement(using: &dice)!
            if event == .start { leavesAloneUntil = mac.now + some(0...700) }
        case ..<0.82:
            if !mac.isConnected {
                event =
                    call.playsAudio ? (chance(0.6) ? .call : .hangUp) : chance(0.3) ? .ring : .call
            } else {
                event = chance(0.7) ? .hangUp : call.usesMicrophone ? .mute : .unmute
            }
        case ..<0.93:
            guard mac.isReadable else { continue }
            event = chance(0.5) ? .loseState : .loseCall
            readableAgain = mac.now + (chance(0.2) ? some(310...450) : some(5...40))
        case ..<0.96:
            guard mac.isReadable else { continue }
            let hangsUp = mac.isConnected && chance(0.5)
            for round in 0..<Int.random(in: 3...30, using: &dice) {
                await replay.play([Step(event: .loseState, seconds: some(3...12))])
                if hangsUp, round == 0 { await replay.play([Step(event: .hangUp, seconds: 0)]) }
                await replay.play([Step(event: .findState, seconds: some(3...12))])
            }
            continue
        default: seconds = some(1...70)
        }
        await replay.play([Step(event: event, seconds: seconds)])
    }
}
