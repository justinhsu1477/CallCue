import CallCueCore
import Foundation
import PretendClock

/// Everything that can happen, in the words of stories.txt. The Chinese ones are the buttons.
enum Event: String, CaseIterable {
    case call
    case hangUp = "hang up"
    case ring
    case mute, unmute
    case headset = "another headset"
    /// All programs, or only the one that carries the call.
    case loseState = "state lost"
    case loseCall = "call process lost"
    case findState = "state back"
    case flicker = "state comes and goes"
    case sleep = "Mac asleep"
    case selfTest = "self-test"
    case start = "手動開始"
    case stop = "停止"
    case decline = "這通不要"
    case delete = "刪除文字"
    case keep = "繼續聽"
    case clear = "清除文字"
}

/// One thing that happens, and the seconds until the next one.
struct Step {
    let event: Event
    let seconds: Double
    var text: String { event.rawValue + String(format: " %g", seconds) }

    /// Reads "call 12, hang up 5, call 1.5, 這通不要 12".
    static func all(in text: String) -> [Step] {
        text.split { $0 == "," || $0.isNewline }.map { part in
            var words = part.split(whereSeparator: \.isWhitespace)
            let seconds = words.last.flatMap { Double($0) }
            if seconds != nil { words.removeLast() }
            guard let event = Event(rawValue: words.joined(separator: " ")) else {
                let known = Event.allCases.map(\.rawValue).joined(separator: ", ")
                print("RED  \"\(part)\" is no part of a story's name, and nothing that can happen.")
                print("     What can happen: \(known)")
                exit(1)
            }
            return Step(event: event, seconds: seconds ?? 0)
        }
    }
}

/// The app's real call code on the pretend Mac, with a user who can press only the buttons that are
/// on the screen. Ten times a second it compares what CallCue does with what it has to do.
@MainActor
final class Replay {
    let name: String
    let monitor: CallMonitor
    private(set) var duty = Duty()
    private var steps: [Step] = []
    private var timesShown = 0
    private var shown: Set<Word> = []
    private var told: [String] = []
    /// When a side may last have been lost for a good reason.
    private var lastTrouble = 0.0
    /// When CallCue last looked for a call. Time asleep does not count.
    private var lastLook = 0.0
    private let sides: Set<Speaker>
    private let checksWords: Bool

    /// - Parameter isSelfTest: Listens to one process, as `--self-test` does, and never to the user.
    init(_ name: String, isSelfTest: Bool = false, checksWords: Bool = true) async {
        self.name = name
        self.checksWords = checksWords
        sides = isSelfTest ? [.other] : [.other, .user]
        monitor = CallMonitor(
            source: isSelfTest ? .process(pid_t(PretendMac.lineCall)) : .line)
        monitor.onCountdown = { [unowned self] in
            timesShown += 1
            tell("the window comes to the front")
        }
        Task(name: "looks for calls") { [monitor] in await monitor.watchForCalls() }
        // Everything begins with CallCue running and LINE open.
        await wait(0.5)
    }

    private func tell(_ what: String) {
        print(String(format: "%6.1f  ", mac.now) + what)
        // A crash must not take the last lines along.
        fflush(nil)
    }

    // MARK: What can happen

    func play(_ steps: [Step]) async {
        for step in steps {
            self.steps.append(step)
            if step.event == .flicker {
                for _ in 0..<Int(step.seconds / 2) {
                    await play(Step.all(in: "state lost 1, state back 1"))
                }
                continue
            }
            if buttons.contains(step.event) {
                tell("the user presses \(step.event.rawValue)")
                press(step.event)
            } else if step.event.rawValue.first!.isASCII {
                tell("--- \(step.event.rawValue)")
                happen(step)
            } else {
                tell("(\(step.event.rawValue) is not on the screen)")
            }
            if step.event != .sleep { await wait(step.seconds) }
        }
    }

    func wait(_ seconds: Double) async {
        for _ in 0..<Int((seconds * 10).rounded()) {
            check()
            try? await Task.sleep(for: .milliseconds(100))
        }
        check()
    }

    private func happen(_ step: Step) {
        func use(microphone: Bool, sound: Bool) {
            mac.processes[PretendMac.lineCall]!.usesMicrophone = microphone
            mac.processes[PretendMac.lineCall]!.playsAudio = sound
        }
        switch step.event {
        case .call, .unmute:
            use(microphone: true, sound: true)
            mac.isConnected = true
        case .mute, .ring: use(microphone: false, sound: true)
        case .hangUp:
            use(microphone: false, sound: false)
            mac.isConnected = false
        case .headset:
            mac.headset += 1
            lastTrouble = mac.now
        case .loseState: mac.listFails = true
        case .loseCall: mac.processes[PretendMac.lineCall]!.isUnreadable = true
        case .findState:
            mac.listFails = false
            mac.processes[PretendMac.lineCall]!.isUnreadable = false
        case .sleep:
            mac.slept += step.seconds
            duty.slept(step.seconds)
        default: break
        }
    }

    /// The same choice as `CallStatusBar` and `CallView` make. `run.sh pages` compares them.
    var buttons: [Event] {
        let clear: [Event] = monitor.session.transcript.isEmpty ? [] : [.clear]
        if monitor.isAskingToDecline { return clear + [.delete, .keep] }
        let stop: [Event] = monitor.session.isListening ? [.stop] : []
        return switch monitor.phase {
        case .countdown, .listening: clear + stop + [.decline]
        case .idle, .skipped: clear + (stop.isEmpty ? [.start] : stop)
        }
    }

    private func press(_ button: Event) {
        switch button {
        case .start: monitor.startManually()
        case .stop: monitor.stopListening()
        case .decline: monitor.declineCurrentCall()
        case .delete: monitor.skipCurrentCall()
        case .keep: monitor.keepListening()
        default: monitor.session.clearTranscript()
        }
        takeLooks()
        if button == .keep || button == .decline && monitor.isAskingToDecline { return }
        // Without any words on the screen it need not ask. Words on their way go as well.
        let isDeclinedAtOnce = button == .decline && duty.work == .listen && shown.isEmpty
        duty.pressed(
            button, at: mac.now,
            deletesWords: isDeclinedAtOnce || button == .delete || button == .clear)
    }

    // MARK: What has to be true

    private func takeLooks() {
        if !mac.looks.isEmpty { lastLook = PretendClock.now }
        for look in mac.looks { duty.looked(at: look.time, look.signs) }
        mac.looks = []
    }

    /// What CallCue does, as its buttons and its bar show it.
    private var work: Duty.Work {
        if monitor.session.isListening { return .listen }
        return switch monitor.phase {
        case .idle: .wait
        case .countdown: .countDown
        case .listening: .listen
        case .skipped: .stayOut
        }
    }

    /// The sides that it hears, which takes the headset that is used now.
    private var heard: Set<Speaker> {
        Set(mac.open.values.filter { $0.headset == mac.headset }.map(\.side))
    }

    /// What CallCue does, shows and hears, each only when it has changed.
    private func tellNews() {
        let sides = heard.map { $0 == .other ? "the other person" : "the user" }
        let news = [
            "CallCue: \(work.rawValue)",
            "on the screen: \(monitor.stopReason ?? "no reason")",
            "it hears \(sides.isEmpty ? "nobody" : sides.sorted().joined(separator: " and "))",
        ]
        for (new, old) in zip(news, told) where new != old { tell(new) }
        told = news
    }

    private func check() {
        takeLooks()
        tellNews()
        // `duty` knows only what CallCue saw, so it would wait together with one that is not looking.
        if mac.isReadable, PretendClock.now - lastLook > 1.05 {
            breaks(
                "It has not looked for a call for more than a second.",
                duty.work == .wait ? .countdown : .hangUp)
        }
        if work != duty.work {
            breaks("What it does is to \(work.rawValue).")
            duty.follow(work, at: mac.now)
        }
        if duty.stoppedItself, monitor.stopReason == nil {
            breaks("It stopped by itself and does not say why.", .byHand)
        }
        if timesShown != duty.timesShown {
            breaks(
                "The window came to the front \(timesShown) times, not \(duty.timesShown).",
                .shownOnce)
            duty.timesShown = timesShown
        }
        checkSides()
        if checksWords { checkWords() }
    }

    private func checkSides() {
        if !sides.isSuperset(of: mac.open.values.map(\.side)) {
            breaks("The microphone is open.", .selfTest)
        }
        if duty.work != .listen, !mac.open.isEmpty { breaks("Sound is still captured.") }
        if duty.signs == .unreadable { lastTrouble = mac.now }
        if duty.work == .listen, heard != sides, mac.now - max(duty.since, lastTrouble) > 5 {
            breaks("After five seconds it still hears only \(heard.count) of \(sides.count) sides.")
        }
    }

    private func checkWords() {
        // In the order of the page, with the unfinished sentence after the others.
        let lines = monitor.session.transcript.parts.map(\.transcript).flatMap { part in
            part.lines.map { (speaker: $0.speaker, words: Word.all(in: $0.text)) }
                + part.inProgress.map { (speaker: $0, words: Word.all(in: $1)) }
                .sorted { $0.words.lexicographicallyPrecedes($1.words) }
        }
        if lines.contains(where: { line in line.words.contains { $0.speaker != line.speaker } }) {
            breaks("There are words under the wrong speaker.", .transcript)
        }
        let order = lines.flatMap(\.words)
        if order != order.sorted() {
            breaks("There are words twice, or not in the order they were spoken.", .transcript)
        }
        let words = Set(order)
        let gone = shown.subtracting(words)
        if !gone.isEmpty { tell("\(Self.text(of: gone)) go") }
        shown = words
        mac.heard = mac.heard.filter { $0.value > duty.wordsFrom - 0.01 }
        // Recognition needs a moment, and waits up to three seconds for the real sample rate.
        let isDue = { (word: Word) in word.start < PretendClock.now - 4.5 }
        let missing = Set(mac.heard.keys.filter(isDue)).subtracting(words)
        if !missing.isEmpty {
            breaks("\(Self.text(of: missing)) are not on the screen.", .wordsStay)
            for word in missing { mac.heard[word] = nil }
        }
        let extra = words.subtracting(mac.heard.keys)
        if !extra.isEmpty {
            breaks("\(Self.text(of: extra)) are on the screen, but \(duty.wordsWent).", .wordsGo)
        }
    }

    private static func text(of words: Set<Word>) -> String {
        let times = words.map(\.start)
        return String(
            format: "%d words, spoken from %.1f s to %.1f s,", words.count, times.min() ?? 0,
            times.max() ?? 0)
    }

    func breaks(_ what: String, _ promise: Promise? = nil) {
        let promise = promise ?? duty.promise
        if let row = knownProblems.first(where: { $0.isMet(promise, duty, work) })?.row {
            return tell("KNOWN PROBLEM: \(row)")
        }
        print(
            """

            RED  \(name)
                 At \(String(format: "%.1f", mac.now)) s CallCue has to \(duty.work.rawValue): at \
            \(String(format: "%.1f", duty.since)) s \(duty.because).
                 \(what)
                 \(promise.rawValue)
                 Steps so far: \(steps.map(\.text).joined(separator: ", "))
            """)
        exit(1)
    }

    func end() -> Never {
        tell("the end, with \(Self.text(of: shown)) on the screen")
        exit(0)
    }
}
