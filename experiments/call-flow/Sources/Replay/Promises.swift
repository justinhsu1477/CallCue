import CallCueCore
import Foundation

/// What CallCue promises, in the words of the document that says so.
enum Promise: String {
    case countdown = "ADR-0003：「偵測到通話會自動開始聽，但先倒數 3 秒，讓使用者能按「這通不要」」"
    case shownOnce = "ADR-0003：「每次偵測到通話，視窗都會到最前面一次…讓使用者來得及拒絕」"
    case refused = "README.md: \"Click \"Not this call\" to keep it out.\""
    case stopped = "README.md: \"\"Stop\" ends listening to this call and keeps the words\""
    case hangUp = "README.md: \"After you hang up, it stops listening\""
    case byHand =
        "ADR-0003：「「手動開始」之後如果連續 30 秒看不到 LINE 在通話，就自己停止聽、保留文字並說明原因」"
    case gaveUp = "docs/engineering.md：「超過 30 秒沒看到通話還在，就關掉收音、保留文字，等這通結束才會再自動聽」"
    case wordsStay = """
        ADR-0003：「它會留到開始聽下一通，或使用者清除文字、結束 CallCue 為止。下一通如果隔不到一分鐘，\
        可能是同一通斷掉再接，所以文字接在後面。」「「這通不要」則先問一次才刪掉文字」
        """
    case wordsGo = """
        README.md: "The transcript stays in memory … until CallCue starts listening to the next call \
        or you clear it or quit."
        """
    case transcript = "GLOSSARY.md：「一次通話轉成的文字，分得出哪句是使用者說的、哪句是對方說的」"
    case selfTest = "CLAUDE.md：「它只接受 `afplay`，也不會開麥克風」"
}

/// Rows of docs/known-problems.md that the replays run into. They do not count as red. Whoever
/// repairs one takes it out here, and the replays that met it check the repair. What CallCue does
/// belongs to it, because a row must not hide another problem at the same moment.
@MainActor let knownProblems: [(row: String, isMet: (Promise, Duty, Duty.Work) -> Bool)] = [
    (
        "通話中卻沒有在聽，打開麥克風才重新倒數",
        {
            $0 == .countdown && $1.work == .countDown && $1.isBack && $1.signs == .sound
                && $2 == .wait
        }
    ),
    (
        "同一通前半段的文字不見了",
        { $0 == .wordsStay && $1.hadStoppedItself && $1.beganLate && $2 == .listen }
    ),
    (
        "前面的文字不見了",
        { $0 == .wordsStay && $1.stoppedUnseen && $1.beganLate && $2 == .listen }
    ),
    (
        "Mac 睡醒後，手動開始的馬上就停了",
        { $0 == .byHand && $1.work == .listen && $1.sleptTooLong && $2 == .wait }
    ),
    (
        "Mac 睡醒後就不再聽這通，要等它結束",
        {
            $0 == .countdown && [.countDown, .listen].contains($1.work) && $1.sleptTooLong
                && $2 == .stayOut
        }
    ),
]

/// What CallCue has to do, worked out only from what it was told about LINE and from what the user
/// pressed.
struct Duty {
    enum Work: String {
        case wait = "wait for a call"
        case countDown = "count down"
        case listen = "listen"
        case stayOut = "stay out of this call"
    }
    private(set) var work = Work.wait
    /// What led to it, when, and the promise behind it.
    private(set) var because = "CallCue was opened"
    private(set) var since = 0.0
    private(set) var promise = Promise.countdown
    /// How often the window has to have come to the front.
    var timesShown = 0
    /// Words from before this are not on the screen any more, for this reason.
    private(set) var wordsFrom = 0.0
    private(set) var wordsWent = ""

    /// What the last look showed, and whether it was the first one that showed anything again.
    private(set) var signs = Signs.quiet
    private(set) var isBack = false
    /// Listening by hand has ended by itself. Until the user starts it again or a call shows.
    private(set) var stoppedItself = false
    /// That was so when this call showed. It may be the same one.
    private(set) var hadStoppedItself = false
    /// 「停止」 ended listening by hand in a call that no look had shown, and none has shown since.
    private(set) var stoppedUnseen = false
    /// With the time asleep, which CallCue counts as well, no look has shown a call for 30 seconds.
    var sleptTooLong: Bool { asleep > 0 && mac.now - lastSeen + asleep > 29.99 }
    /// Listening has just begun, more than a minute after it last ended.
    var beganLate: Bool { mac.now - since < 0.15 && since - stoppedAt > 60.01 }

    private var isInCall = false
    /// No look has shown that call. CallCue only stays out of it in case there is one.
    private var isGuess = false
    private var isByHand = false
    /// Whether the words are from the call that is still going on, as far as anybody can tell.
    private var isSameCall = false
    private var countsFrom = 0.0
    private var stoppedAt = -Double.infinity
    private var lastNotQuiet = -Double.infinity
    /// When a look last showed a call, or when the user started to listen by hand.
    private var lastSeen = -Double.infinity
    /// Seconds that the Mac slept since then.
    private var asleep = 0.0

    mutating func looked(at time: Double, _ signs: Signs) {
        isBack = self.signs == .unreadable && signs != .unreadable
        self.signs = signs
        switch signs {
        case .unreadable: lastNotQuiet = time
        case .quiet:
            // Two rows of docs/known-problems.md, as ADR-0003 says: 「新的一通沒有倒數就開始聽，視窗也沒有到最前面」
            // and 「新的一通沒有倒數，也沒有在聽」.
            // A countdown starts over after LINE could not be read, so there nothing goes on.
            if time - lastNotQuiet > 1.99 || isBack && work == .countDown { hangUpShowed(at: time) }
        case .sound, .microphone:
            (lastNotQuiet, lastSeen, asleep, isGuess) = (time, time, 0, false)
            if signs == .microphone, !isInCall {
                callShowed(at: time)
            } else if work == .countDown {
                // It may be another call by now. 「又倒數一次，但視窗沒有再到最前面」 is in known-problems.md.
                if isBack { countsFrom = time }
                if time - countsFrom > 2.99 {
                    listen(at: time, because: "nobody had refused the call in time", .countdown)
                }
            }
        }
        guard time - lastSeen > 29.99, signs == .unreadable || !isInCall else { return }
        if isByHand {
            stopItself(at: time)
        } else if work == .listen || work == .countDown {
            turn(
                to: .stayOut, at: time, because: "no look had shown a call for 30 seconds", .gaveUp)
        }
    }

    mutating func pressed(_ button: Event, at time: Double, deletesWords: Bool) {
        let because = "the user pressed \(button.rawValue)"
        switch button {
        case .start:
            (isByHand, lastSeen, asleep) = (true, time, 0)
            listen(at: time, because: because, .byHand)
        case .stop:
            isByHand = false
            if !isInCall, signs != .quiet { (isInCall, isGuess) = (true, true) }
            stoppedUnseen = !isInCall
            turn(to: isInCall ? .stayOut : .wait, at: time, because: because, .stopped)
        case .decline, .delete: turn(to: .stayOut, at: time, because: because, .refused)
        default: break
        }
        if deletesWords { (wordsFrom, wordsWent) = (time, because) }
    }

    /// Time asleep is no time in which a call could have shown.
    mutating func slept(_ seconds: Double) {
        lastSeen += seconds
        asleep += seconds
    }

    /// After a known problem what CallCue does is taken as right, so that the replay can go on.
    mutating func follow(_ work: Work, at time: Double) {
        if isByHand { return stopItself(at: time) }
        isInCall = work != .wait
        turn(to: work, at: time, because: "it ran into a known problem", promise)
    }

    private mutating func callShowed(at time: Double) {
        (isInCall, hadStoppedItself, stoppedItself) = (true, stoppedItself, false)
        stoppedUnseen = false
        guard !isByHand else { return }
        timesShown += 1
        countsFrom = time
        turn(to: .countDown, at: time, because: "a call showed", .countdown)
    }

    private mutating func hangUpShowed(at time: Double) {
        isSameCall = false
        guard isInCall else { return }
        isInCall = false
        // Nobody knows that there was a call, so its end cannot end listening by hand.
        if isByHand, isGuess { return }
        isByHand = false
        turn(to: .wait, at: time, because: "the hang-up showed", .hangUp)
    }

    private mutating func listen(at time: Double, because: String, _ promise: Promise) {
        // 「偵測到下一通之前再按一次，會當成同一通，文字接在後面。」
        if !isSameCall, !(isByHand && stoppedItself), !stoppedUnseen, time - stoppedAt > 60.01 {
            (wordsFrom, wordsWent) = (time, "CallCue began to listen to the next call")
        }
        stoppedItself = false
        turn(to: .listen, at: time, because: because, promise)
    }

    private mutating func stopItself(at time: Double) {
        turn(to: .wait, at: time, because: "no look had shown a call for 30 seconds", .byHand)
        // A call that shows from now on is a new one to CallCue, also if it is the same.
        (isByHand, isInCall, stoppedItself, stoppedUnseen) = (false, false, true, false)
    }

    private mutating func turn(
        to next: Work, at time: Double, because: String, _ promise: Promise
    ) {
        if work == .listen { (stoppedAt, isSameCall, hadStoppedItself) = (time, isInCall, false) }
        (work, since, self.because, self.promise) = (next, time, because, promise)
    }
}
