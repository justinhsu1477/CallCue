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

    private let reading: PlanReading

    /// Drafts of everything the model found, with plans it reported twice joined into one.
    public static func all(
        _ found: [FoundPlan], in transcript: Transcript, today: PlanDay
    ) -> [PlanDraft] {
        guard !transcript.lines.isEmpty else { return [] }
        var context = DayContext()
        let lines = transcript.lines.map {
            SpokenLine($0.text, speaker: $0.speaker, today: today, context: &context)
        }
        // "沒有計畫" is how the model sometimes says that it found nothing. "掰掰" is no plan.
        let named = found.filter {
            $0.title.wholeMatch(
                of: /(?:沒有?|無)(?:任何|其他|明確的?)?(?:計畫|計劃|約定|安排|行程|活動)?|掰掰?|再見/) == nil
        }
        // The model sometimes counts past the end of a short call.
        let clamped = named.map {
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
    /// between them sounds like a move, or the later one names no other day.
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
        let old = days(earlier.lowerBound...end)
        let new = days(later).subtracting(old)
        guard !old.isEmpty, !new.isEmpty else { return nil }
        // The refusal that led to the next day is often the last line of the earlier report.
        let mayMove = lines[end...later.upperBound].contains { $0.mayMove || $0.isCorrection }
        // "那明天見" at the end repeats the first plan. Without a word of the second it is one plan.
        let isShared = !days(later).isDisjoint(with: old)
        let isAccepted = later.contains { index in
            lines[index].days.last?.day.map(new.contains) ?? false
                && lines[(index + 1)...].first { $0.speaker != lines[index].speaker }?.isAcceptance
                    ?? false
        }
        return mayMove || isShared && !isAccepted ? nil : end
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
        // The model mixes up two lunches, so the days and times of one are no choice for the other.
        title = SpokenTitle.clean(found.title, in: transcript, today: today)
        reading = PlanReading(
            lines, range: range, titleWords: Self.words(of: title),
            waitsForEnd: title.contains(/[接載送搭回]|打烊|收攤|關[門店]/), isAlone: hasTwin)
        place = SpokenPlace.clean(
            found.place, title: found.title, in: transcript, today: today)
        lineNumbers = hasTwin ? range.lowerBound + 1...range.upperBound + 1 : nil
        dayChoices = Set(reading.days.map(\.day)).sorted()
        timeChoices = Self.choices(reading.allTimes)
        let unknown =
            /(?:改|換|延|挪|移).{0,4}(?:下+個?(?:禮拜|星期|週|周|月)(?![一二三四五六日天1-6末])|月[初底]|過年|別天|其他天)/
        mayMoveToUnknownDay = lines[range].contains { $0.text.contains(unknown) }
    }

    private var lines: [SpokenLine] { reading.lines }
    private var range: ClosedRange<Int> { reading.range }
    private typealias TimeMention = PlanReading.TimeMention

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
        reading.days.reduce(into: []) { result, mention in
            guard !result.contains(where: { $0.words == mention.words && $0.day == mention.day })
            else { return }
            result.append((mention.words, mention.day))
        }
    }

    /// What "七點半" and the like mean, once for each wording.
    public var timeWords: [(words: String, time: TimeChoice)] {
        reading.allTimes.reduce(into: []) { result, mention in
            let choices = timeChoices.filter { $0.matches(mention.readings) }
            guard let choice = choices.first, choices.count == 1,
                !result.contains(where: { $0.words == mention.words && $0.time == choice })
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
        timeChoices.count > 1
            || !timeChoices.isEmpty
                && !reading.allTimes.contains { range.contains($0.line) && !$0.isWeak }
    }

    private var nearDays: [PlanReading.DayMention] { reading.nearDays }
    private var nearTimes: [TimeMention] { reading.nearTimes }

    /// The agreed day, or every day it may be.
    ///
    /// - Parameter others: How the other plans of the call ended. In "禮拜五看電影，禮拜六爬山" the
    ///   Saturday is no doubt about the film.
    func days(
        _ outcome: PlanOutcome, others: [(draft: PlanDraft, outcome: PlanOutcome)]
    ) -> [PlanDay] {
        guard !isPutOff(outcome.day.picked) else { return [] }
        // The clear day it competes with may stand outside the lines of the plan.
        if let weak = outcome.day.picked,
            reading.days.contains(where: { $0.day == weak && $0.isWeak }),
            let rival = nearDays.last(where: { !$0.isWeak })?.day
                ?? reading.days.last(where: { !$0.isWeak })?.day
        {
            let clear = PlanOutcome(ending: outcome.ending, day: .day(rival), time: outcome.time)
            return Set(days(clear, others: others) + [weak]).sorted()
        }
        let near: [Named<PlanDay>] = nearDays.map { ($0.line, $0.range, $0.day) }
        let agreed: Set<PlanDay>
        switch outcome.day {
        case .unknown: return []
        case .cannotTell:
            // The new day may come after the lines that the model gave.
            guard let first = near.first?.line else { return [] }
            let later: [Named<PlanDay>] = reading.days.filter { $0.line >= first }
                .map { ($0.line, $0.range, $0.day) }
            agreed = Set(later.map(\.value)).filter { !isOnlyRefused($0, in: later) }
        case .day(let day):
            let named = Self.without(
                others.compactMap(\.outcome.day.picked), day, in: near, value: \.value)
            // The trip back is a detail of the plan and does not take its day away.
            let ownDays = Self.without(
                others.filter { $0.outcome.ending == .stands }.compactMap(\.outcome.day.picked),
                day,
                in: near, value: \.value)
            // After "明天吃火鍋" and "禮拜六也吃火鍋", "明天見" is about the first of the two.
            let isTwins = others.contains { other in
                other.draft.found.hasSameTitle(as: found)
                    && other.draft.found.lines.lowerBound < found.lines.lowerBound
                    && other.draft.nearDays.contains { $0.day == day }
            }
            agreed = checked(day, against: named).union(isTwins ? named.map(\.value) : [])
                .union(stillAgreed(before: day, in: ownDays, where: isSettled(_:in:)))
        }
        // "禮拜一到禮拜三都可以" may stand in a line that belongs to another plan.
        let all: [Named<PlanDay>] = reading.days.map { ($0.line, $0.range, $0.day) }
        let open = agreed.reduce(into: agreed) { open, day in
            let isNear = near.contains { $0.value == day }
            open.formUnion(leftOpen(with: day, among: isNear ? near : all))
            open.formUnion(alternative(to: day))
        }
        return open.count == 1 && isShakenByUnread ? [] : open.sorted()
    }

    /// The day or time agreed before another one was named, when nothing between them moves the plan.
    /// In "禮拜六去泡溫泉，住一晚" and then "禮拜天幾點回來" the trip still starts on Saturday.
    private func stillAgreed<Value: Hashable>(
        before new: Value, in named: [Named<Value>], where isAgreed: (Int, [Named<Value>]) -> Bool
    ) -> Set<Value> {
        let first = named.first { $0.value == new }?.line ?? 0
        let earlier = named.indices.last {
            named[$0].line < first && named[$0].value != new && isAgreed($0, named)
        }
        guard let earlier, case let line = named[earlier].line,
            !lines[(line + 1)...].contains(where: { $0.mayMove || $0.isAlternative }),
            !reading.days.contains(where: { $0.line > line && $0.isShift && !$0.isWeak }),
            !reading.times.contains(where: { $0.line > line && $0.isShift && !$0.isWeak })
        else { return [] }
        return [named[earlier].value]
    }

    /// Whether the other speaker said yes to it, also when it was only told, as in "禮拜六去看展".
    private func isSettled<Value: Equatable>(_ index: Int, in named: [Named<Value>]) -> Bool {
        isAccepted(index, in: named)
            || stance(index, in: named) == .mentions
                && reply(to: named[index].line)?.isAcceptance ?? false
    }

    /// Whether the last day named for the plan is one that code cannot work out, as in
    /// "禮拜六…最後一個禮拜六". The day that was read is then not certain.
    private var isShakenByUnread: Bool {
        // "過年去花蓮" does not take the day of another plan.
        if nearDays.isEmpty,
            lines[found.lines].contains(where: { $0.text.contains(/過年|除夕|初[一二三四五]|中秋|元旦/) })
        {
            return true
        }
        guard let unread = reading.unread.last else { return false }
        return !nearDays.contains {
            $0.line > unread.line
                || $0.line == unread.line && $0.range.lowerBound >= unread.range.upperBound
        }
    }

    /// "禮拜六我要加班，禮拜六不行" names a day on which the plan cannot be.
    private func isOnlyRefused<Value: Equatable>(_ value: Value, in named: [Named<Value>]) -> Bool {
        let stances = named.indices.filter { named[$0].value == value }.map {
            stance($0, in: named)
        }
        return stances.last == .refuses && !stances.contains(.offers) && !stances.contains(.accepts)
    }

    /// Whether "禮拜五晚上六點吃火鍋，我不行" speaks against six o'clock and not against Friday: the hour
    /// stands before the refusal, and another one is then suggested.
    private func refusesOnlyHour(_ day: Named<PlanDay>) -> Bool {
        let line = lines[day.line]
        guard let hour = line.times.first(where: { $0.range.lowerBound >= day.range.upperBound })
        else { return false }
        let refused = nearTimes.filter { $0.line == day.line && $0.range == hour.range }
        return SpokenReply(String(line.text[hour.range.upperBound...])).declinesHour
            || nearTimes.contains {
                $0.line > day.line && Set($0.readings).isDisjoint(with: refused.flatMap(\.readings))
            }
    }

    /// Leaves out what another plan picked, unless this one picked it as well or has nothing else.
    private static func without<Mention, Value: Equatable>(
        _ taken: [Value], _ picked: Value?, in named: [Mention], value: (Mention) -> Value
    ) -> [Mention] {
        let rest = named.filter { value($0) == picked || !taken.contains(value($0)) }
        return rest.isEmpty ? named : rest
    }

    /// The model's pick, joined by another one when the words around it speak against the pick.
    /// The user is then asked. Words never take the pick away: "我要帶我女兒過去" sounds like a
    /// refusal and is none.
    private func checked<Value: Hashable>(
        _ picked: Value, against named: [Named<Value>]
    ) -> Set<Value> {
        let named = Self.withoutTwins(named, picked)
        guard let last = named.last else { return [picked] }
        // It comes from another part of the call and may belong to something else.
        guard named.contains(where: { $0.value == picked }) else {
            return Set(named.map(\.value)).union([picked])
        }
        if let kept = keptAfterRefusal(named) { return [picked, kept] }
        let isConfirmed = isConfirmed(last.value, in: named)
        if picked == last.value {
            // Named once and never answered with a "好".
            guard !isConfirmed,
                let before = named.last(where: {
                    $0.value != picked && !isOnlyRefused($0.value, in: named)
                })
            else { return [picked] }
            return [picked, before.value]
        }
        return isConfirmed ? [picked, last.value] : [picked]
    }

    /// Words that name two days or times count as one of them here. `leftOpen` adds the other.
    private static func withoutTwins<Value: Equatable>(
        _ named: [Named<Value>], _ picked: Value?
    ) -> [Named<Value>] {
        named.filter { mention in
            let twins = named.filter { $0.line == mention.line && $0.range == mention.range }
            let one = twins.first { $0.value == picked } ?? twins.last
            return one?.value == mention.value
        }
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
        // The next day ends what is said about this one, also when it is no choice.
        let spoken = Value.self == PlanDay.self ? line.days.map(\.range) : line.times.map(\.range)
        let next = (named.filter { $0.line == mention.line }.map(\.range) + spoken)
            .map(\.lowerBound).filter { $0 >= mention.range.upperBound }.min()
        let about = String(line.text[mention.range.upperBound..<(next ?? line.text.endIndex)])
        let words = SpokenReply(about)
        if words.declines {
            let isHour = (mention.value as? PlanDay).map {
                refusesOnlyHour((mention.line, mention.range, $0))
            }
            return isHour ?? false ? .offers : .refuses
        }
        if line.isAcceptance || words.agrees { return .accepts }
        // "隔天中午一起吃飯" is counted from a day that was only named for that.
        if line.shifts.contains(where: { $0.isNeighbour && $0.range == mention.range }) {
            return .offers
        }
        // "禮拜五我要加班" only refuses when Friday was just suggested by the other speaker.
        let isAnswer =
            named[..<index].last { $0.line < mention.line }
            .map { $0.value == mention.value && lines[$0.line].speaker != line.speaker } ?? false
        if isAnswer, words.givesReason { return .refuses }
        // "禮拜六喔？" leaves it open, but "禮拜六喔，那幾點？" goes along with it. So does an hour, also
        // "那晚一個小時？".
        if isAnswer {
            let goesAlong =
                !line.times.isEmpty || line.shifts.contains { $0.minutes != 0 }
                || line.text.contains(/幾點|好了|就/)
            return goesAlong ? .offers : .doubts
        }
        return line.isProposal ? .offers : .mentions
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
        let agreed = named[..<first].indices.last { isSettled($0, in: named) }
        guard let agreed else { return isTakenBack ? named[..<first].last?.value : nil }
        let value = named[agreed].value
        let wasGivenUp = named.indices.contains {
            $0 > agreed && named[$0].value == value && stance($0, in: named) == .refuses
        }
        return wasGivenUp ? nil : value
    }

    /// "禮拜六或禮拜天都可以" leaves both open until someone names one of them alone. So do "週末" and
    /// "禮拜一到禮拜三", which name several days with the same words.
    private func leftOpen<Value: Hashable>(
        with picked: Value, among named: [(line: Int, range: Range<String.Index>, value: Value)]
    ) -> Set<Value> {
        guard let last = named.last(where: { $0.value == picked })?.line else { return [picked] }
        let inLine = named.filter { $0.line == last }
        func areEither(_ a: Range<String.Index>, _ b: Range<String.Index>) -> Bool {
            a.upperBound <= b.lowerBound
                && lines[last].text[a.upperBound..<b.lowerBound]
                    .wholeMatch(of: /[，, ]*(?:、|或是?|或者|還是|[到至~～–—-])[，, ]*/) != nil
        }
        var words = inLine.filter { $0.value == picked }.map(\.range)
        for range in (inLine + inLine.reversed()).map(\.range)
        where words.contains(where: { areEither($0, range) || areEither(range, $0) }) {
            words.append(range)
        }
        return Set(inLine.filter { words.contains($0.range) }.map(\.value))
    }

    /// "下禮拜一" when a pause put "或者禮拜二" into a line of its own.
    private func alternative(to day: PlanDay) -> Set<PlanDay> {
        guard let last = reading.days.last(where: { $0.day == day }),
            lines[last.line].text[..<last.range.lowerBound].wholeMatch(of: /(?:或是?|或者)[，, ]*/)
                != nil,
            let before = reading.days.last(where: { $0.line < last.line }),
            lines[before.line].speaker == lines[last.line].speaker
        else { return [] }
        return [before.day]
    }

    /// Every reading of the agreed time, or none when no time was said for these days.
    func times(
        _ outcome: PlanOutcome, on days: [PlanDay],
        others: [(draft: PlanDraft, outcome: PlanOutcome)]
    ) -> [ClockTime] {
        let pickedDays = outcome.day.picked.map { [$0] } ?? days
        // "我明天要考試，早上九點" names no hour for a plan on another day. Nor does "禮拜天三點回來" for a trip,
        // even while both days are offered.
        func isWayBack(_ time: TimeMention) -> Bool {
            lines[time.line].clause(around: time.range).contains(/回(?:來|到?家|程)/)
        }
        func isOfAnotherDay(_ time: TimeMention) -> Bool {
            guard let only = time.onlyDays, !only.isSuperset(of: days) else { return false }
            return isWayBack(time) || !(outcome.day.picked.map(only.contains) ?? false)
        }
        // "那我禮拜六去游泳" may take over the hour of "明天早上十點有團".
        func isForAnother(_ time: TimeMention) -> Bool {
            isOfAnotherDay(time)
                && (isWayBack(time) || !reading.mayTakeOver(time, on: Set(pickedDays)))
        }
        if let weak = outcome.time, !nearTimes.contains(where: { weak.matches($0.readings) }),
            reading.times.contains(where: { $0.isWeak && weak.matches($0.readings) }),
            let rival = Self.choices(nearTimes).last
        {
            let clear = PlanOutcome(ending: outcome.ending, day: outcome.day, time: rival)
            return times(clear, on: days, others: others) + weak.readings
        }
        var near = nearTimes.filter { !isForAnother($0) }
        // "改到禮拜天下午" ends a "晚上七點" said before. Nobody named an hour for the afternoon. When only a day of
        // "這個週末" was refused, it ends the way back, as in "禮拜天早上去，下午四點回來".
        if days.count == 1, let moved = nearDays.last(where: { $0.day == days[0] }),
            let period = nearDays.last(where: { $0.day == days[0] && $0.period != nil })?.period
        {
            let isMove = nearDays.contains { $0.day != days[0] && $0.line <= moved.line }
            near.removeAll { time in
                !time.readings.contains { PlanTime.isIn(period, $0) }
                    && (isMove || !reading.refusedDays.isEmpty && isWayBack(time))
            }
        }
        // "改下午好不好" ends "早上十點" on the same day as well.
        if let moved = movedPeriod {
            near = near.compactMap { time in
                let readings = time.readings.filter { PlanTime.isIn(moved.period, $0) }
                // An hour that the model picked is never taken away.
                return time.line > moved.line || outcome.time?.matches(time.readings) ?? false
                    ? time
                    : readings.isEmpty
                        ? nil
                        : .init(
                            line: time.line, readings: readings, range: time.range,
                            words: time.words)
            }
            if near.isEmpty { return [] }
        }
        // In "禮拜四七點吃飯，禮拜天十點開會" the ten belongs to the other day.
        let sameDay = near.filter {
            reading.daysInForce($0.line, before: $0.range.lowerBound)
                .map { !$0.isDisjoint(with: days) } ?? false
        }
        if !sameDay.isEmpty { near = sameDay }
        // "禮拜天三點回來" says nothing about a trip that starts on Saturday. The hour that was said for
        // the picked day always stays.
        if !near.isEmpty, near.allSatisfy({ isSaidForAnother($0, than: pickedDays) }) { return [] }
        // While the day is open and each has its own hour, so is the hour.
        let hoursOfDays = near.compactMap {
            reading.daysInForce($0.line, before: $0.range.lowerBound)
        }
        if days.count > 1, let first = hoursOfDays.first,
            hoursOfDays.contains(where: { $0.isDisjoint(with: first) })
        {
            return Self.choices(near).flatMap(\.readings)
        }
        near = Self.without(others.compactMap(\.outcome.time), outcome.time, in: near) { mention in
            timeChoices.first { $0.matches(mention.readings) }
                ?? TimeChoice(readings: mention.readings)
        }
        let choices = Self.choices(near)
        guard let picked = outcome.time else {
            if near.allSatisfy(\.isWeak) { return [] }
            // After "禮拜天三點回來", the hour in "飯店十一點退房" may belong to either day. In "也是十點嗎？" after
            // "明天早上十點有團" it is the morning as well.
            let asides = reading.times.filter { time in
                range.contains(time.line) && isOfAnotherDay(time)
                    && !reading.days.contains { !$0.isWeak && $0.line > time.line }
            }
            return Self.choices(asides + near).flatMap(\.readings)
        }
        guard !near.isEmpty else {
            // A hike has no hour when the only one was said in "晚上七點再去吃火鍋" or for another day.
            let isOthers = reading.times.filter { picked.matches($0.readings) }.allSatisfy { time in
                isForAnother(time)
                    || !isNamed(beside: time)
                        && others.contains {
                            $0.outcome.ending == .stands && $0.draft.isNamed(beside: time)
                        }
            }
            return nearTimes.isEmpty && !isOthers ? picked.readings : []
        }
        let named = near.compactMap { mention in
            choices.first { $0.matches(mention.readings) }.map { (mention.line, mention.range, $0) }
        }
        let same = choices.first { $0.matches(picked.readings) } ?? picked
        // "好啊，我六點下班" agrees to the plan and offers no six o'clock. "好啊，可是不能太晚" still
        // agrees to the hour before it.
        let earlier = stillAgreed(before: same, in: named) { index, named in
            let line = named[index].line
            let isAgreedWithLimit =
                stance(index, in: named) == .offers
                && reply(to: line).map { $0.startsWithYes && $0.times.isEmpty } ?? false
            return !lines[line].isAcceptance && (isAccepted(index, in: named) || isAgreedWithLimit)
        }
        let agreed = checked(same, against: named).union(earlier)
        guard agreed.count == 1, let only = agreed.first else { return agreed.flatMap(\.readings) }
        return leftOpen(with: only, among: named).flatMap(\.readings)
    }

    /// Whether an hour was said together with a day that is not the plan's, and nothing moved the plan
    /// from one to the other: "禮拜天三點回來" after the plan, or "我今天早上九點去跑步" before it.
    private func isSaidForAnother(_ time: TimeMention, than days: [PlanDay]) -> Bool {
        let own = nearDays.filter {
            $0.line == time.line && $0.range.upperBound <= time.range.lowerBound
        }.map(\.day)
        guard !own.isEmpty, let last = own.last,
            let first = nearDays.first(where: { days.contains($0.day) }),
            first.line != time.line, first.day != last, !own.contains(first.day)
        else { return false }
        if first.line < time.line {
            return !lines[first.line...time.line].dropFirst().contains(where: \.mayMove)
        }
        // "我要訂明天晚上七點", "我明天晚上七點過去" and "我明天晚上七點沒空" leave the hour to a plan that begins later.
        let line = lines[time.line]
        let before = line.text[..<time.range.lowerBound].split { "。？?！!".contains($0) }.last ?? ""
        let after = line.text[time.range.upperBound...]
        return !reading.mayTakeOver(time, on: Set(days)) && !line.isProposal && !line.declines
            && !SpokenReply(line.text).agrees
            && !after.contains(/^(?:的|我?會?(?:過?去拿?|到|比較好)?[喔啊啦了欸]?(?:[，,。！!]|$))/)
            && (before.contains("我")
                ? before.contains(/我(?!們)/) : before.contains("今天") && after.contains(/^[我去]/))
            && !line.clause(around: time.range).contains("你")
    }

    /// Whether the words around a time say what the plan is, as in "晚上七點再去吃火鍋".
    private func isNamed(beside time: TimeMention) -> Bool {
        let text = lines[time.line].text
        let clause = text[time.range.lowerBound...].prefix { !"，,。？?！!".contains($0) }
        return Self.words(of: title).contains(where: clause.contains)
    }

    /// Every two characters of the title that stand together.
    private static func words(of title: String) -> [String] {
        zip(title, title.dropFirst()).map { String([$0, $1]) }
    }

    /// A part of the day that the plan moved to after its last hour was named.
    private var movedPeriod: (line: Int, period: String)? {
        guard let line = range.last(where: { lines[$0].movedPeriod != nil }),
            let moved = lines[line].movedPeriod,
            nearTimes.contains(where: { $0.line < line }),
            !nearTimes.contains(where: { $0.line >= line })
        else { return nil }
        let reply = reply(to: line)
        let isRefused = reply.map { $0.declines || SpokenReply($0.text).givesReason } ?? false
        let isAccepted = reply?.isAcceptance ?? false || lines[line].text.contains("好了")
        guard !isRefused, moved.isClear || isAccepted else { return nil }
        return (line, moved.period)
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
            in: reading.days.filter { around.contains($0.line) && !$0.isWeak }, value: \.day
        ).map { Named<PlanDay>($0.line, $0.range, $0.day) }
        // "禮拜六見" and "後天別忘了" are only said about a plan that stands. "禮拜六就不去了，再見" is not.
        if let last = days.last, last.value == outcome.day.picked ?? last.value {
            let text = lines[last.line].text
            let isGoodbye =
                text[last.range.upperBound...].prefixMatch(of: /[^，,。再看意聽不沒]{0,8}見(?!面)/) != nil
            if isGoodbye || text.contains(/(?:不要|別)忘/), !text.contains(/取消|算了|不[去能爬]|沒/) {
                return true
            }
        }
        let times = reading.times.filter { around.contains($0.line) && !$0.isWeak }.compactMap {
            mention in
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
        let isAboutThis =
            line.text.contains(/^[喔哦嗯啊欸好那，, ]*(?:我看|看來|可能|只能|先|就|要)*延/)
            || Self.words(of: title).contains(where: line.text.contains)
            || line.days.contains { day in
                // "我考試延期了，禮拜五可以去" puts off nothing on Friday.
                reading.days.contains { $0.day == day.day }
                    && line.text[day.range.upperBound...].contains(/^[^，,。？?！!]*延/)
            }
        let isRefused = reply(to: index).map { $0.text.contains(/不用|不要|不必|不行|照舊/) } ?? false
        return isAboutThis && !isRefused && !nearDays.contains { $0.line > index }
    }

    /// The line that best proves the agreed day and time.
    func quote(days: [PlanDay], time: PlanTime?) -> String {
        if time == nil, let movedPeriod { return lines[movedPeriod.line].text }
        func proof(_ index: Int) -> Int {
            let named = reading.days.filter { $0.line == index && days.contains($0.day) }
            guard !named.isEmpty else { return 0 }
            let hasTime = reading.times.contains { mention in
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
        let isOwnTime =
            outcome.time.map { !$0.matches(whole.time?.options ?? $0.readings) } ?? false
        let isMeeting = (isNameless || namesNoActivity) && !isOwnTime
        let isChange = title.contains(/^(?:提早|提前|延後|延期|晚點|晚一點|更改|取消|[改換](?:到|成|時間|日期|期))/)
        if isMeeting || isChange, !Set(days).isDisjoint(with: whole.days) {
            return draft.isClose(to: self)
        }
        return mayBelongTo == whole.title && outcome.ending == .detail && !isOwnTime
    }

    /// Whether the title leaves open what they will do, as "見面", "在家" and "選擇一天" do.
    var namesNoActivity: Bool {
        title.contains(/^[^，,]{0,6}(?:見|見面|碰面|會面|集合)$|^在家$|^[選挑][選擇]?(?:一天|日期|時間)$/)
    }

    /// Whether the title says nothing beside a time, as in "下午三點去".
    var isNameless: Bool {
        let named = SpokenTime.all(in: title, days: []).reduce(0) {
            $0 + title.distance(from: $1.range.lowerBound, to: $1.range.upperBound)
        }
        return title.count - named <= 1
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
