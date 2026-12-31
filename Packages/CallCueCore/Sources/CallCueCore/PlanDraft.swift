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
        var isWeekend = false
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
        let lines = transcript.lines.map { SpokenLine($0.text, speaker: $0.speaker, today: today) }
        // "沒有計畫" is how the model sometimes says that it found nothing. "掰掰" is no plan.
        let inside = found.filter {
            lines.indices.contains($0.lines.lowerBound)
                && $0.title.prefixMatch(of: /沒有|無|掰|再見/) == nil
        }
        let joined = FoundPlan.joined(inside).map {
            FoundPlan(
                title: $0.title, place: $0.place, lines: $0.lines.clamped(to: 0...lines.count - 1))
        }
        return joined.reduce(into: []) { drafts, found in
            let others = joined.map(\.lines).filter { $0 != found.lines }
            let found = FoundPlan(
                title: found.title, place: found.place,
                lines: extended(found.lines, in: lines, others: others))
            var draft = PlanDraft(found, lines: lines, transcript: transcript, today: today)
            draft.mayBelongTo = drafts.first { $0.range.overlaps(draft.range) }?.title
            drafts.append(draft)
        }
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
        _ found: FoundPlan, lines: [SpokenLine], transcript: Transcript, today: PlanDay
    ) {
        let range = found.lines
        self.found = found
        self.lines = lines
        self.range = range
        title = SpokenTitle.clean(found.title, in: transcript)
        place = SpokenPlace.clean(
            found.place, title: found.title, in: transcript, today: today)
        days = Self.dayMentions(in: lines, range: range)
        times = Self.timeMentions(in: lines, range: range, days: days)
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
                        isWeekend: spoken.isWeekend))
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
        let named = Set(mentions.filter { !$0.isWeekend }.map(\.day))
        let isSettled = mentions.contains { $0.isWeekend && named.contains($0.day) }
        return isSettled ? mentions.filter { !$0.isWeekend } : mentions
    }

    private static func timeMentions(
        in lines: [SpokenLine], range: ClosedRange<Int>, days: [DayMention]
    ) -> [TimeMention] {
        let spoken = lines.enumerated().flatMap { index, line in
            line.times.map { (line: index, time: $0) }
        }
        let isDoubtful = spoken.contains { !$0.time.isDoubtful && range.contains($0.line) }
        var mentions: [TimeMention] = []
        for (index, line) in lines.enumerated() {
            for time in line.times where !(time.isDoubtful && isDoubtful) {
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
        let moves = lines[index].text.contains(/改|換|提早|提前|延|早一點|晚一點|^[^，,]{0,3}那/)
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
        let taken = others.compactMap(\.day.picked)
        let named = Self.without(taken, outcome.day.picked, in: nearDays, value: \.day)
        let near = Set(named.map(\.day))
        let picked: Set<PlanDay>
        switch outcome.day {
        case .unknown: return []
        case .cannotTell: picked = near
        case .day(let day):
            picked = checked(day, against: named.map { ($0.line, $0.day) })
        }
        guard picked.count == 1, let day = picked.first else { return picked.sorted() }
        return leftOpen(with: day, among: nearDays.map { ($0.line, $0.range, $0.day) }).sorted()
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
        _ picked: Value, against named: [(line: Int, value: Value)]
    ) -> Set<Value> {
        guard let last = named.last else { return [picked] }
        // It comes from another part of the call and may belong to something else.
        guard named.contains(where: { $0.value == picked }) else {
            return Set(named.map(\.value)).union([picked])
        }
        let isAccepted =
            lines[(last.line + 1)...].first { $0.speaker != lines[last.line].speaker }
            .map { $0.isAcceptance && lines[last.line].isProposal } ?? false
        let wasRepeated = Set(named.filter { $0.value == last.value }.map(\.line)).count > 1
        if picked == last.value {
            // Named once and never answered with a "好".
            guard !isAccepted, !wasRepeated, !lines[last.line].isAcceptance,
                let before = named.last(where: { $0.value != picked })
            else { return [picked] }
            return [picked, before.value]
        }
        return isAccepted || wasRepeated ? [picked, last.value] : [picked]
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
        let agreed = checked(same, against: named.map { ($0.0, $0.2) })
        return (agreed.count == 1 ? leftOpen(with: same, among: named) : agreed)
            .flatMap(\.readings)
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
            in: days.filter { around.contains($0.line) }, value: \.day)
        // "禮拜六見" and "後天別忘了" are only said about a plan that stands.
        if let last = days.last, last.day == outcome.day.picked ?? last.day,
            lines[last.line].text.contains(/見(?!面)|(?:不要|別)忘/)
        {
            return true
        }
        let times = times.filter { around.contains($0.line) }.compactMap { mention in
            timeChoices.first { $0.matches(mention.readings) }.map { (mention.line, $0) }
        }
        return isNamedAgain(days.map { ($0.line, $0.day) }) || isNamedAgain(times)
    }

    /// "禮拜四", then "禮拜五呢？", then "好吧，禮拜四就禮拜四".
    private func isNamedAgain<Value: Equatable>(_ named: [(line: Int, value: Value)]) -> Bool {
        guard let last = named.last, !lines[last.line].text.contains(/不|沒|取消|算了/),
            let other = named.lastIndex(where: { $0.value != last.value })
        else { return false }
        return named[..<other].contains { $0.value == last.value }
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
