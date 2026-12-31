import Foundation

/// A plan the model found, with every day and time that code read in the call.
///
/// Several can be named for one plan, as when it moved or a move was refused. Only someone who
/// understands the whole call can tell which one was agreed last, so the model is asked to choose
/// among them (`PlanOutcome`). It can never name a day or time of its own (ADR-0004).
public struct PlanDraft: Sendable {
    /// What the model reported.
    public let found: FoundPlan
    public let title: String
    public let place: String?
    /// Every day named in the call that may be the plan's, earliest first.
    public let dayChoices: [PlanDay]
    /// Every time named in the call that may be the plan's, in the order spoken.
    public let timeChoices: [TimeChoice]
    /// Whether the words may move the plan to a day that cannot be worked out, as in "改到下個月".
    public let mayMoveToUnknownDay: Bool
    /// An earlier plan in the same lines. This one may be no more than a detail of it, such as
    /// leaving early for a dinner.
    public private(set) var mayBelongTo: String?

    /// Where it was talked about, counted from 1, when another plan has the same title.
    public let lineNumbers: ClosedRange<Int>?

    /// The lines of `found` and those around them that belong to the plan.
    private let range: ClosedRange<Int>
    private let lines: [SpokenLine]
    private let days: [DayMention]
    private let times: [TimeMention]

    private struct DayMention {
        let line: Int
        let day: PlanDay
        let range: Range<String.Index>
        /// "下午" in "禮拜天下午", when no hour follows.
        let period: String?
        var isOpen = false
        /// "往後一個禮拜" is counted from a day that was named, not from another shift.
        var isShift = false
    }

    private struct TimeMention {
        let line: Int
        let readings: [ClockTime]
        let range: Range<String.Index>
        let words: String
        var isShift = false
    }

    /// Drafts of everything the model found, with plans it reported twice joined into one.
    public static func all(
        _ found: [FoundPlan], in transcript: Transcript, today: PlanDay
    ) -> [PlanDraft] {
        let lines = transcript.lines.reduce(into: [SpokenLine]()) { lines, line in
            lines.append(
                SpokenLine(
                    line.text, speaker: line.speaker, today: today, after: lines.map(\.days)))
        }
        // "沒有計畫" is how the model sometimes says that it found nothing. "掰掰" is no plan.
        let inside = found.filter {
            lines.indices.contains($0.lines.lowerBound)
                && $0.title.prefixMatch(of: /沒有|無|掰|再見/) == nil
        }
        let clamped = inside.map {
            FoundPlan(
                title: $0.title, place: $0.place, lines: $0.lines.clamped(to: 0...lines.count - 1))
        }
        let joined = clamped.reduce(into: [FoundPlan]()) { result, plan in
            // The model sometimes reports a plan that moved once per day.
            guard let same = result.lastIndex(where: { $0.hasSameTitle(as: plan) }) else {
                return result.append(plan)
            }
            if let end = endBefore(plan.lines, of: result[same].lines, in: lines) {
                result[same].end(at: end)
                result.append(plan)
            } else {
                result[same].join(plan)
            }
        }
        return joined.reduce(into: []) { drafts, found in
            let others = joined.map(\.lines).filter { $0 != found.lines }
            var draft = PlanDraft(
                found, range: extended(found.lines, in: lines, others: others), lines: lines,
                transcript: transcript, today: today,
                hasTwin: joined.count { $0.hasSameTitle(as: found) } > 1)
            draft.mayBelongTo = drafts.first { $0.range.overlaps(draft.range) }?.title
            drafts.append(draft)
        }
    }

    /// The last line of an earlier report when a later one with the same title is another plan, as in
    /// "明天中午一起吃飯" and then "禮拜六晚上我媽也約你來吃飯". Nil when both are one plan: something
    /// between them sounds like a move, or they share a day.
    private static func endBefore(
        _ later: ClosedRange<Int>, of earlier: ClosedRange<Int>, in lines: [SpokenLine]
    ) -> Int? {
        // The model often counts the first line of the next plan to this one as well.
        guard earlier.lowerBound < later.lowerBound, earlier.upperBound <= later.upperBound
        else { return nil }
        let end = min(earlier.upperBound, later.lowerBound - 1)
        func days(_ range: ClosedRange<Int>) -> Set<PlanDay> {
            Set(lines[range].flatMap(\.days).compactMap(\.day))
        }
        let (old, new) = (days(earlier.lowerBound...end), days(later))
        guard !old.isEmpty, !new.isEmpty, old.isDisjoint(with: new) else { return nil }
        let mayMove = lines[(end + 1)...later.upperBound].contains {
            $0.declines || $0.returnsToEarlier || $0.callsOff
                || $0.text.contains(/改|換|不然|還是|挪|移|提早|提前|呢/)
        }
        return mayMove ? nil : end
    }

    /// Two more lines at each end, and everything since the day was first named. The model often
    /// leaves out the question that named the day or the reply that corrects the time. Lines of
    /// another plan are never taken.
    private static func extended(
        _ range: ClosedRange<Int>, in lines: [SpokenLine], others: [ClosedRange<Int>]
    ) -> ClosedRange<Int> {
        let next = others.map(\.lowerBound).filter { $0 > range.upperBound }.min() ?? lines.count
        let end = max(range.upperBound, min(range.upperBound + 2, next - 1))
        var start = range.lowerBound
        func reach(back index: Int?) {
            guard let index, index >= 0, index < start,
                !others.contains(where: { $0.overlaps(index...(start - 1)) })
            else { return }
            start = index
        }
        reach(back: start - 1)
        reach(back: start - 1)
        let named = lines.enumerated().flatMap { index, line in
            line.days.compactMap(\.day).map { (line: index, day: $0) }
        }
        if !named.contains(where: { range.contains($0.line) }) {
            reach(back: named.last { $0.line < start }?.line)
        }
        if let day = named.last(where: { (start...range.upperBound).contains($0.line) })?.day {
            reach(back: named.first { $0.day == day }?.line)
        }
        return start...end
    }

    private init(
        _ found: FoundPlan, range: ClosedRange<Int>, lines: [SpokenLine],
        transcript: Transcript, today: PlanDay, hasTwin: Bool
    ) {
        self.found = found
        self.lines = lines
        self.range = range
        title = SpokenTitle.clean(found.title, in: transcript, today: today)
        place = SpokenPlace.clean(
            found.place, title: found.title, in: transcript, today: today)
        lineNumbers = hasTwin ? range.lowerBound + 1...range.upperBound + 1 : nil
        // The model mixes up two lunches, so the days and times of one are no choice for the other.
        let days = Self.dayMentions(in: lines, range: range)
            .filter { !hasTwin || range.contains($0.line) }
        self.days = days
        times = Self.timeMentions(in: lines, range: range, days: days)
            .filter { !hasTwin || range.contains($0.line) }
        dayChoices = Set(days.map(\.day)).sorted()
        timeChoices = Self.choices(times)
        let unknown =
            /(?:改|換|延|挪|移).{0,4}(?:下+個?(?:禮拜|星期|週|周|月)(?![一二三四五六日天1-6末])|月[初底]|過年|別天|其他天)/
        mayMoveToUnknownDay = lines[range].contains { $0.text.contains(unknown) }
    }

    // MARK: Reading the call

    private static func dayMentions(
        in lines: [SpokenLine], range: ClosedRange<Int>
    ) -> [DayMention] {
        var mentions: [DayMention] = []
        for (index, line) in lines.enumerated() {
            for spoken in line.days {
                guard let day = spoken.day else { continue }
                mentions.append(
                    .init(
                        line: index, day: day, range: spoken.range,
                        period: line.period(after: spoken.range.upperBound),
                        isOpen: spoken.isOpen))
            }
            for shift in SpokenShift.all(in: line.text) where shift.days != 0 {
                let base = mentions.last {
                    range.contains($0.line) && !$0.isShift
                        && ($0.line < index || $0.range.upperBound <= shift.start)
                }
                guard range.contains(index), let base else { continue }
                mentions.append(
                    .init(
                        line: index, day: base.day.adding(days: shift.days),
                        range: shift.start..<line.text.endIndex, period: nil, isShift: true))
            }
        }
        // "週末" followed by "禮拜六好了" is Saturday.
        let named = Set(mentions.filter { !$0.isOpen }.map(\.day))
        let isSettled = mentions.contains { $0.isOpen && named.contains($0.day) }
        return isSettled ? mentions.filter { !$0.isOpen } : mentions
    }

    private static func timeMentions(
        in lines: [SpokenLine], range: ClosedRange<Int>, days: [DayMention]
    ) -> [TimeMention] {
        let spoken = lines.enumerated().flatMap { index, line in
            line.times.map { (line: index, time: $0) }
        }
        let isDoubtful = spoken.contains { !$0.time.isDoubtful && range.contains($0.line) }
        // "四點以後都可以" is only a limit once "那五點" follows.
        func isPassedLimit(_ limit: SpokenTime, at index: Int) -> Bool {
            guard limit.limit != nil else { return false }
            return spoken.contains { line, time in
                line > index && range.contains(line) && time.limit == nil && !time.isDoubtful
                    && limit.allows(time)
            }
        }
        var mentions: [TimeMention] = []
        for (index, line) in lines.enumerated() {
            for time in line.times
            where !(time.isDoubtful && isDoubtful) && !isPassedLimit(time, at: index) {
                let hours = hours(of: time, at: index, spoken: spoken, lines: lines, range: range)
                mentions.append(
                    .init(
                        line: index,
                        readings: hours.map { ClockTime(hour: $0, minute: time.minute) },
                        range: time.range, words: String(line.text[time.range])))
            }
            for shift in SpokenShift.all(in: line.text) where shift.minutes != 0 {
                let base = mentions.last {
                    range.contains($0.line) && !$0.isShift
                        && ($0.line < index || $0.range.upperBound <= shift.start)
                }
                guard range.contains(index), let base else { continue }
                let readings = base.readings.compactMap { $0.adding(minutes: shift.minutes) }
                mentions.append(
                    .init(
                        line: index, readings: readings, range: shift.start..<line.text.endIndex,
                        words: String(line.text[shift.start...]), isShift: true))
            }
        }
        return mentions
    }

    /// An hour without a period takes the one spoken with the day or the same hour, so
    /// "禮拜五晚上" answered by "好，七點" is 19:00. Otherwise it keeps the period of the time before
    /// it. When the words disagree, both readings stay.
    private static func hours(
        of time: SpokenTime, at index: Int, spoken: [(line: Int, time: SpokenTime)],
        lines: [SpokenLine], range: ClosedRange<Int>
    ) -> [Int] {
        let open = PlanTime.hours(time.hour, period: time.period)
        guard time.period == nil, open.count > 1 else { return open }
        let near = spoken.filter { range.contains($0.line) }
        let withDay = lines[range].flatMap { line in
            line.days.filter { $0.day != nil }.compactMap {
                line.period(after: $0.range.upperBound, for: time.hour)
            }
        }
        let sameHour = near.filter { $0.time.hour == time.hour }.compactMap(\.time.period)
        let agreed = Set((withDay + sameHour).map { PlanTime.hours(time.hour, period: $0) })
        if let only = agreed.first { return agreed.count == 1 ? only : open }

        // "早上可以" answered by "那九點".
        if let offered = lines[range.lowerBound...max(index, range.lowerBound)]
            .compactMap(\.offeredPeriod).last,
            PlanTime.isUsual(hour: time.hour, period: offered),
            !near.contains(where: { $0.time.period != nil })
        {
            return PlanTime.hours(time.hour, period: offered)
        }
        let before = near.last {
            $0.time.period != nil
                && ($0.line < index
                    || $0.line == index && $0.time.range.upperBound <= time.range.lowerBound)
        }
        guard let period = before?.time.period, PlanTime.isUsual(hour: time.hour, period: period)
        else { return open }
        // "早上九點開會，七點吃飯" does not mean seven in the morning, unless something moves.
        let isMorning = PlanTime.hours(9, period: period) == [9]
        let moves = lines[index].text.contains(/改|換|還是|提早|提前|延|早一點|晚一點|太[早晚]|^[^，,]{0,3}那/)
        return isMorning && !moves ? open : PlanTime.hours(time.hour, period: period)
    }

    /// Joins the times that can be the same: "七點" and "晚上七點" are one choice, 19:00.
    private static func choices(_ times: [TimeMention]) -> [TimeChoice] {
        times.reduce(into: []) { result, time in
            if let same = result.lastIndex(where: { $0.matches(time.readings) }) {
                if time.readings.count < result[same].readings.count {
                    result[same] = TimeChoice(readings: time.readings)
                }
            } else {
                result.append(TimeChoice(readings: time.readings))
            }
        }
    }

    /// What "下禮拜三" and the like mean, once for each wording.
    public var dayWords: [(words: String, day: PlanDay)] {
        days.reduce(into: []) { result, mention in
            let words = String(lines[mention.line].text[mention.range])
            guard !result.contains(where: { $0.words == words && $0.day == mention.day }) else {
                return
            }
            result.append((words, mention.day))
        }
    }

    /// What "七點半" and the like mean, once for each wording.
    public var timeWords: [(words: String, time: TimeChoice)] {
        times.reduce(into: []) { result, mention in
            let choices = timeChoices.filter { $0.matches(mention.readings) }
            guard let choice = choices.first, choices.count == 1,
                !result.contains(where: { $0.words == mention.words })
            else { return }
            result.append((mention.words, choice))
        }
    }

    // MARK: Settling on what was agreed

    /// Whether the model has to choose among the days, because the lines of the plan do not name
    /// exactly one or the rest of the call names others.
    public var needsDay: Bool {
        dayChoices.count > 1 || mayMoveToUnknownDay || nearDays.isEmpty && !dayChoices.isEmpty
    }

    public var needsTime: Bool {
        timeChoices.count > 1 || nearTimes.isEmpty && !timeChoices.isEmpty
    }

    private var nearDays: [DayMention] { days.filter { range.contains($0.line) } }
    private var nearTimes: [TimeMention] { times.filter { range.contains($0.line) } }

    /// The agreed day, or every day it may be.
    ///
    /// - Parameter others: How the other plans of the call ended. In "禮拜五看電影，禮拜六爬山" the
    ///   Saturday is no doubt about the film.
    func days(_ outcome: PlanOutcome, others: [PlanOutcome]) -> [PlanDay] {
        guard !isPutOff(outcome.day.picked) else { return [] }
        let taken = others.compactMap(\.day.picked)
        let named = Self.without(taken, outcome.day.picked, in: nearDays, value: \.day)
        let near = Set(named.map(\.day))
        let picked: Set<PlanDay>
        switch outcome.day {
        case .unknown: return []
        case .cannotTell: picked = near
        case .day(let day):
            picked = checked(day, against: named.map { ($0.line, $0.range, $0.day) })
        }
        guard picked.count == 1, let day = picked.first else { return picked.sorted() }
        let open = leftOpen(with: day, among: nearDays.map { ($0.line, $0.range, $0.day) })
        return open.union(alternative(to: day)).sorted()
    }

    /// Leaves out what another plan picked, unless this one picked it as well or has nothing else.
    private static func without<Mention, Value: Equatable>(
        _ taken: [Value], _ picked: Value?, in named: [Mention], value: (Mention) -> Value
    ) -> [Mention] {
        let rest = named.filter { value($0) == picked || !taken.contains(value($0)) }
        return rest.isEmpty ? named : rest
    }

    /// The model's pick, joined by another one when the words around it speak against the pick.
    /// The user is then asked. A wrong day is worse than a question.
    private func checked<Value: Hashable>(
        _ picked: Value, against named: [Named<Value>]
    ) -> Set<Value> {
        guard let last = named.last else { return [picked] }
        // It comes from another part of the call and may belong to something else.
        guard named.contains(where: { $0.value == picked }) else {
            return Set(named.map(\.value)).union([picked])
        }
        if let kept = keptAfterRefusal(named) {
            // "禮拜五我要上到六點" and then "那七點？" may still settle on Friday.
            let goesOn = lines[(last.line + 1)...].contains {
                !$0.returnsToEarlier && !$0.times.isEmpty && $0.isProposal
            }
            return picked != last.value || goesOn ? [picked, kept] : [kept]
        }
        let isConfirmed = isConfirmed(last.value, in: named)
        if picked == last.value {
            // Named once and never answered with a "好".
            guard !isConfirmed, let before = named.last(where: { $0.value != picked })
            else { return [picked] }
            return [picked, before.value]
        }
        return isConfirmed ? [picked, last.value] : [picked]
    }

    private typealias Named<Value> = (line: Int, range: Range<String.Index>, value: Value)

    /// How the speaker takes a day or time when naming it.
    private enum Stance {
        case offers, accepts, refuses, mentions
        /// Repeats what was just suggested without saying yes or no.
        case doubts
    }

    private func stance<Value: Equatable>(
        _ index: Int, in named: [Named<Value>]
    ) -> Stance {
        let mention = named[index]
        let line = lines[mention.line]
        let next = named[(index + 1)...].first {
            $0.line == mention.line && $0.range.lowerBound >= mention.range.upperBound
        }
        let about = String(
            line.text[mention.range.upperBound..<(next?.range.lowerBound ?? line.text.endIndex)])
        let words = SpokenReply(about)
        if words.declines { return .refuses }
        if line.isAcceptance || words.agrees { return .accepts }
        // "禮拜五我要加班" only refuses when Friday was just suggested by the other speaker.
        let isAnswer =
            named[..<index].last { $0.line < mention.line }
            .map { $0.value == mention.value && lines[$0.line].speaker != line.speaker } ?? false
        if isAnswer, words.givesReason { return .refuses }
        return line.isProposal ? .offers : isAnswer ? .doubts : .mentions
    }

    /// The first line of the other speaker after a line.
    private func reply(to line: Int) -> SpokenLine? {
        lines[(line + 1)...].first { $0.speaker != lines[line].speaker }
    }

    /// Whether a "好" answers the mention or is part of it.
    private func isAccepted<Value: Equatable>(_ index: Int, in named: [Named<Value>]) -> Bool {
        switch stance(index, in: named) {
        case .accepts: true
        case .offers: reply(to: named[index].line)?.isAcceptance ?? false
        case .refuses, .mentions, .doubts: false
        }
    }

    /// Whether both speakers settled on it. Naming it again counts only when that suggests or
    /// accepts it: "禮拜五我要加班" does not make "還是禮拜五？" an agreement.
    private func isConfirmed<Value: Equatable>(_ value: Value, in named: [Named<Value>]) -> Bool {
        let mentions = named.indices.filter { named[$0].value == value }
        guard let last = mentions.last, stance(last, in: named) != .refuses else { return false }
        let supporting = mentions.filter {
            [.offers, .accepts, .mentions].contains(stance($0, in: named))
        }
        return isAccepted(last, in: named)
            || Set(supporting.map { named[$0].line }).count > 1
    }

    /// What was agreed before a move that was only suggested and then refused, or taken back with
    /// "那照舊". Nil when no such move ends the call.
    private func keptAfterRefusal<Value: Equatable>(_ named: [Named<Value>]) -> Value? {
        guard let last = named.last,
            let first = named.firstIndex(where: { $0.value == last.value })
        else { return nil }
        let moves = named.indices.filter { named[$0].value == last.value }
        // Once accepted, a refusal is a change of mind and the user is asked.
        guard !moves.contains(where: { isAccepted($0, in: named) }) else { return nil }
        let isRefused =
            stance(named.count - 1, in: named) == .refuses
            || (reply(to: last.line).map { $0.declines || SpokenReply($0.text).givesReason }
                ?? false)
        let isTakenBack =
            lines[(last.line + 1)...].contains(where: \.returnsToEarlier)
            && (isRefused || lines[named[first].line].isAlternative)
        guard isRefused || isTakenBack else { return nil }
        let agreed = named[..<first].indices.last {
            isAccepted($0, in: named)
                || stance($0, in: named) == .mentions
                    && reply(to: named[$0].line)?.isAcceptance ?? false
        }
        guard let agreed else { return isTakenBack ? named[..<first].last?.value : nil }
        let value = named[agreed].value
        let wasGivenUp = named.indices.contains {
            $0 > agreed && named[$0].value == value && stance($0, in: named) == .refuses
        }
        return wasGivenUp ? nil : value
    }

    /// "禮拜六或禮拜天都可以" leaves both open until someone names one of them alone.
    private func leftOpen<Value: Hashable>(
        with picked: Value, among named: [(line: Int, range: Range<String.Index>, value: Value)]
    ) -> Set<Value> {
        guard let last = named.last(where: { $0.value == picked })?.line else { return [picked] }
        let inLine = named.filter { $0.line == last }
        var open: Set<Value> = [picked]
        for (a, b) in zip(inLine, inLine.dropFirst()) where [a.value, b.value].contains(picked) {
            // "週末" names both days with the same words.
            let isWeekend = a.range == b.range
            let isEither =
                a.range.upperBound <= b.range.lowerBound
                && lines[last].text[a.range.upperBound..<b.range.lowerBound]
                    .wholeMatch(of: /[，,、 ]*(?:或是?|或者|還是)[，, ]*/) != nil
            if isWeekend || isEither { open.formUnion([a.value, b.value]) }
        }
        return open
    }

    /// "下禮拜一" when a pause put "或者禮拜二" into a line of its own.
    private func alternative(to day: PlanDay) -> Set<PlanDay> {
        guard let last = days.last(where: { $0.day == day }),
            lines[last.line].text[..<last.range.lowerBound].wholeMatch(of: /(?:或是?|或者)[，, ]*/)
                != nil,
            let before = days.last(where: { $0.line < last.line }),
            lines[before.line].speaker == lines[last.line].speaker
        else { return [] }
        return [before.day]
    }

    /// Every reading of the agreed time, or none when no time was said for these days.
    func times(
        _ outcome: PlanOutcome, on days: [PlanDay], others: [PlanOutcome]
    ) -> [ClockTime] {
        var near = nearTimes
        // "改到禮拜天下午" ends a "晚上七點" said before. Nobody named an hour for the afternoon.
        if days.count == 1, let moved = nearDays.last(where: { $0.day == days[0] }),
            let period = nearDays.last(where: { $0.day == days[0] && $0.period != nil })?.period,
            nearDays.contains(where: { $0.day != days[0] && $0.line <= moved.line })
        {
            near.removeAll { time in
                !time.readings.contains { PlanTime.isIn(period, $0) }
            }
        }
        // In "禮拜四七點吃飯，禮拜天十點開會" the ten belongs to the other day.
        let sameDay = near.filter { time in
            let day = nearDays.last {
                $0.line < time.line
                    || $0.line == time.line && $0.range.lowerBound < time.range.lowerBound
            }
            return day.map { days.contains($0.day) } ?? false
        }
        if !sameDay.isEmpty { near = sameDay }
        near = Self.without(others.compactMap(\.time), outcome.time, in: near) { mention in
            timeChoices.first { $0.matches(mention.readings) }
                ?? TimeChoice(readings: mention.readings)
        }
        let choices = Self.choices(near)
        guard let picked = outcome.time else { return choices.flatMap(\.readings) }
        guard !near.isEmpty else { return nearTimes.isEmpty ? picked.readings : [] }
        let named = near.compactMap { mention in
            choices.first { $0.matches(mention.readings) }.map { (mention.line, mention.range, $0) }
        }
        let same = choices.first { $0.matches(picked.readings) } ?? picked
        let agreed = checked(same, against: named)
        guard agreed.count == 1, let only = agreed.first else { return agreed.flatMap(\.readings) }
        return leftOpen(with: only, among: named).flatMap(\.readings)
    }

    /// Whether the speakers name the plan's day or time once more after everything else, so that it
    /// stands whatever the model answers. It takes a refused move for a cancelled plan at times.
    ///
    /// - Parameter others: The other plans that stand.
    func isConfirmedAtTheEnd(
        _ outcome: PlanOutcome, others: [(draft: PlanDraft, outcome: PlanOutcome)]
    ) -> Bool {
        // Up to where another plan starts. "禮拜五要出去玩" is none, only the reason for refusing.
        let next = others.map(\.draft.range.lowerBound).filter { $0 > range.lowerBound }.min()
        let around = range.lowerBound..<max(next ?? lines.count, range.upperBound + 1)
        let days = Self.without(
            others.compactMap(\.outcome.day.picked), outcome.day.picked,
            in: days.filter { around.contains($0.line) }, value: \.day
        ).map { Named<PlanDay>($0.line, $0.range, $0.day) }
        // "禮拜六見" and "後天別忘了" are only said about a plan that stands.
        if let last = days.last, last.value == outcome.day.picked ?? last.value,
            lines[last.line].text.contains(/見(?!面)|(?:不要|別)忘/)
        {
            return true
        }
        let times = times.filter { around.contains($0.line) }.compactMap { mention in
            timeChoices.first { $0.matches(mention.readings) }
                .map { Named<TimeChoice>(mention.line, mention.range, $0) }
        }
        return isNamedAgain(days) || isNamedAgain(times) || isOnlyMoveRefused(days)
            || isOnlyMoveRefused(times)
    }

    /// "還是後天？" and "後天我要加班" leave the plan where it was, unless someone then drops it.
    private func isOnlyMoveRefused<Value: Equatable>(_ named: [Named<Value>]) -> Bool {
        guard let kept = keptAfterRefusal(named),
            let agreed = named.last(where: { $0.value == kept })
        else { return false }
        return !lines[agreed.line...].contains(where: \.callsOff)
    }

    /// "禮拜四", then "禮拜五呢？", then "好吧，禮拜四就禮拜四".
    private func isNamedAgain<Value: Equatable>(_ named: [Named<Value>]) -> Bool {
        guard let last = named.last, !lines[last.line].text.contains(/不|沒|取消|算了/),
            stance(named.count - 1, in: named) != .refuses,
            let other = named.lastIndex(where: { $0.value != last.value })
        else { return false }
        return named[..<other].contains { $0.value == last.value }
    }

    /// "先延後好不好" and then no new day. The old day no longer stands.
    private func isPutOff(_ picked: PlanDay?) -> Bool {
        let index = lines.indices.last { index in
            lines[index].isPutOff
                && (range.contains(index) || lines[index].days.contains { $0.day == picked })
        }
        guard let index else { return false }
        let line = lines[index]
        // "阿明的婚禮延後了" is about something else. "看來要延期了" is about what was just said.
        let words = zip(title, title.dropFirst()).map { String([$0, $1]) }
        let isAboutThis =
            line.text.contains(/^[喔哦嗯啊欸好那，, ]*(?:我看|看來|可能|只能|先|就|要)*延/)
            || words.contains(where: line.text.contains)
            || line.days.contains { day in
                // "我考試延期了，禮拜五可以去" puts off nothing on Friday.
                days.contains { $0.day == day.day }
                    && line.text[day.range.upperBound...].contains(/^[^，,。？?！!]*延/)
            }
        let isRefused = reply(to: index).map { $0.text.contains(/不用|不要|不必|不行|照舊/) } ?? false
        return isAboutThis && !isRefused && !nearDays.contains { $0.line > index }
    }

    /// The line that best proves the agreed day and time.
    func quote(days: [PlanDay], time: PlanTime?) -> String {
        func proof(_ index: Int) -> Int {
            let named = self.days.filter { $0.line == index && days.contains($0.day) }
            guard !named.isEmpty else { return 0 }
            let hasTime = times.contains { mention in
                mention.line == index
                    && mention.readings.contains { time?.options.contains($0) ?? false }
            }
            return hasTime ? 3 : named.contains { $0.period != nil } ? 2 : 1
        }
        let near = range.filter { proof($0) > 0 }
        // The day may have been picked from another part of the call.
        let candidates = near.isEmpty ? lines.indices.filter { proof($0) > 0 } : near
        let best = candidates.map(proof).max()
        return candidates.last { proof($0) == best }.map { lines[$0].text } ?? ""
    }

    /// Whether this is only a detail of the plan before it. A time of its own speaks against that,
    /// as in "六點吃飯，八點看電影", unless it is only about a change, as in "提早開始".
    func isDetail(
        _ outcome: PlanOutcome, on days: [PlanDay], of whole: Plan, in draft: PlanDraft
    ) -> Bool {
        let namesNothing =
            /^(?:提早|提前|延後|延期|晚點|晚一點|更改|取消|[改換](?:到|成|時間|日期|期))|^[^，,]{0,6}(?:見|見面|碰面|會面|集合)$/
        if title.contains(namesNothing), !Set(days).isDisjoint(with: whole.days) {
            return draft.isClose(to: self)
        }
        guard mayBelongTo == whole.title else { return false }
        let isOwnTime = outcome.time.map { !$0.matches(whole.time?.options ?? $0.readings) }
        return outcome.ending == .detail && !(isOwnTime ?? false)
    }

    /// Whether the speakers put it off, as in "改天有空再去". Without a day it is not worth a mention.
    var isVague: Bool {
        lines[range].contains { $0.text.contains(/改天|有空再|找時間|下次|再說/) }
    }

    /// Whether they meet without seeing each other in person, as in an online interview.
    public var isOnline: Bool {
        lines[range].contains { $0.text.contains(/線上|視訊/) }
    }

    /// Whether the lines only name a day that has passed, as in "上個月那場喜宴".
    var isPast: Bool {
        let near = lines[found.lines]
        return near.flatMap(\.days).allSatisfy { $0.day == nil }
            && near.contains { $0.text.contains(/昨天|前天|去年|上+個?(?:月|禮拜|星期|週|周)/) }
    }

    /// Whether both were found in the same part of the call.
    func isClose(to other: PlanDraft) -> Bool {
        (range.lowerBound - 1...range.upperBound + 1).overlaps(other.range)
    }
}

/// One time named in a call. "七點" alone has two readings.
public struct TimeChoice: Hashable, Sendable {
    public let readings: [ClockTime]

    /// Whether both can be the same time.
    func matches(_ other: [ClockTime]) -> Bool {
        Set(readings).isSubset(of: other) || Set(readings).isSuperset(of: other)
    }
}

/// How a plan ended in the call, chosen from what code read in it.
public struct PlanOutcome: Sendable {
    public enum Day: Sendable {
        case day(PlanDay)
        /// Moved to a day that was not named.
        case unknown
        case cannotTell

        var picked: PlanDay? { if case .day(let day) = self { day } else { nil } }
    }

    public enum Ending: String, Codable, Sendable {
        case stands
        /// Cancelled, declined, or somebody else's.
        case fellThrough
        /// Only a detail of the plan in `mayBelongTo`.
        case detail
    }

    public let ending: Ending
    public let day: Day
    /// Nil when it cannot be told.
    public let time: TimeChoice?

    public init(ending: Ending, day: Day, time: TimeChoice?) {
        self.ending = ending
        self.day = day
        self.time = time
    }
}
