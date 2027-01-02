import Foundation

/// The weeks, months and days named so far in a call, which tell what a bare "禮拜五" or "六號" can
/// mean.
///
/// What is carried over is a choice and no answer: after "下禮拜你哪天有空", "禮拜五" is listed as
/// this Friday and as the one next week. It is the only answer when the same day was just named.
struct DayContext {
    private typealias Named = (day: PlanDay, line: Int)

    private var line = 0
    /// Monday of the last named week, and the first of the last named month.
    private var week: Named?
    private var month: Named?
    /// The last week that somebody suggested. "我下禮拜要出國" suggests none, and "下禮拜一好嗎？" names a day.
    private var offeredWeek: Named?
    /// "下禮拜五" and "三月六號". `isEither` is one of the days of "這個週末".
    private var weekdays: [(day: PlanDay, line: Int, isEither: Bool)] = []
    private var dates: [Named] = []
    /// The dates in the line before.
    private var lastDates: [PlanDay] = []

    /// "Just named" reaches from a question over the "好啊" to the next line of the same speaker.
    private static let justNamed = 2
    /// How many lines a named week or month still counts.
    private static let stillNamed = 4

    /// Reads the days of the next line.
    mutating func settle(
        _ found: [SpokenDate], in text: String, today: PlanDay
    ) -> [SpokenDate] {
        var result: [SpokenDate] = []
        var position = text.startIndex
        var skipsNext = false
        for (index, spoken) in found.enumerated() {
            guard !skipsNext else {
                skipsNext = false
                continue
            }
            listen(
                to: text[position..<max(position, spoken.range.upperBound)], days: found,
                today: today)
            position = max(position, spoken.range.upperBound)
            // "二十號，禮拜六" or "禮拜六，二十號" is one day, and the weekday tells the month.
            if let next = found.dropFirst(index + 1).first,
                let day = sameDay(spoken, next, in: text, today: today)
            {
                let range = spoken.range.lowerBound..<next.range.upperBound
                result.append(SpokenDate(day: day, range: range, kind: .date))
                dates.append((day, line))
                month = (day.inMonth(offset: 0, day: 1) ?? day, line)
                skipsNext = true
                continue
            }
            let days = meanings(of: spoken, after: result.last, in: text, today: today)
            // "下禮拜一到禮拜三都可以" names the Tuesday as well, "上禮拜一到禮拜三都在下雨" no day.
            if let end = found.dropFirst(index + 1).first, spoken.reaches(end, in: text),
                case let all = (days ?? [spoken.day].compactMap(\.self))
                    .flatMap({ Self.days(from: $0, to: end) }), spoken.day == nil || !all.isEmpty
            {
                if all.isEmpty { result.append(spoken) }
                let range = spoken.range.lowerBound..<end.range.upperBound
                // "禮拜一到五" is every week, so each of them is the next one, unless they talk about "下禮拜".
                // "禮拜一到三" are days in a row, and "禮拜三" after it may also be the one a week earlier.
                let isOneWeek = spoken.kind == .weekdayInWeek || spoken.isDate
                let isEveryWeek =
                    all.count > 4 && spoken.isWeekday && end.isWeekday
                    && (weekInForce ?? today) <= today
                let listed = all.map { day in
                    let earlier = day.adding(days: -7)
                    return isEveryWeek && earlier > today ? earlier : day
                }
                result += listed.map {
                    SpokenDate(day: $0, range: range, isEither: true, kind: spoken.kind)
                }
                weekdays += listed.map { ($0, isOneWeek ? line : line - Self.justNamed - 1, true) }
                skipsNext = true
                continue
            }
            if let days {
                result += days.map {
                    SpokenDate(day: $0, range: spoken.range, kind: spoken.kind)
                }
            } else {
                result.append(spoken)
            }
            remember(spoken, as: days)
        }
        listen(to: text[position...], days: found, today: today)
        lastDates = result.filter(\.isDate).compactMap(\.day)
        line += 1
        return result
    }

    /// Keeps "下禮拜" and "十月" even without a day.
    private mutating func listen(to words: Substring, days: [SpokenDate], today: PlanDay) {
        for match in words.matches(of: /(下+|這)個?(?:禮拜|星期|週|周|拜[一二三四五六])/) {
            let weeks = match.output.1 == "這" ? 0 : match.output.1.count
            week = (today.adding(days: 7 * weeks - today.weekday), line)
            guard !days.contains(where: { $0.range.overlaps(match.range) }) else { continue }
            let clause = words[match.range.upperBound...].prefix { !"，,。！!".contains($0) }
            let reply = SpokenReply(String(clause))
            if !reply.declines, !reply.isRemark {
                offeredWeek = week
            } else if offeredWeek?.day == week?.day {
                offeredWeek = nil
            }
        }
        guard
            let match = words.matches(
                of: /(下+|這)個?月|([0-9]{1,2}|[一二三四五六七八九十]{1,2})月/
            ).last
        else { return }
        let offset: Int
        if let prefix = match.output.1 {
            offset = prefix == "這" ? 0 : prefix.count
        } else {
            guard let spoken = match.output.2.flatMap(SpokenNumber.value) else { return }
            offset = (spoken - today.month + 12) % 12
        }
        month = today.inMonth(offset: offset, day: 1).map { ($0, line) }
    }

    /// Monday of the week that they still talk about.
    private var weekInForce: PlanDay? {
        week.flatMap { line - $0.line <= Self.stillNamed ? $0.day : nil }
    }

    /// Every day that the bare words can mean, or nil when they mean what they say.
    private func meanings(
        of spoken: SpokenDate, after previous: SpokenDate?, in text: String, today: PlanDay
    ) -> [PlanDay]? {
        switch spoken.kind {
        case .weekday(let weekday):
            if let day = dayBefore(spoken, weekday: weekday, in: text) { return [day] }
            let same = weekdays.last { $0.day.weekday == weekday }
            if let same, line - same.line <= Self.justNamed {
                // "下禮拜好不好？" said since then leaves open which of the two it is. After "這個週末", which is no
                // certain day either, every other week does.
                let others = [offeredWeek, same.isEither ? week : nil].map { week in
                    week.flatMap { $0.line >= same.line ? $0.day.adding(days: weekday) : nil }
                }
                return Self.choices(same.day, others, today: today) ?? [same.day]
            }
            return Self.choices(
                spoken.day, [same?.day, weekInForce?.adding(days: weekday)], today: today)
        case .number(let number):
            let same = dates.last { $0.day.day == number }
            if let same, line - same.line <= Self.justNamed { return [same.day] }
            let inMonth = month.flatMap { month in
                line - month.line <= Self.stillNamed
                    ? month.day.inMonth(offset: 0, day: number) : nil
            }
            // "十號不行，十一號呢" stays in one month.
            if let previous, previous.isDate, let day = previous.day,
                previous.range.upperBound <= spoken.range.lowerBound,
                text[previous.range.upperBound..<spoken.range.lowerBound].count <= 4,
                let next = day.inMonth(offset: 0, day: number), next >= today,
                dates.contains(where: { $0.day == day })
            {
                return [next]
            }
            return Self.choices(spoken.day, [same?.day, inMonth], today: today)
        default: return nil
        }
    }

    /// Every day up to the end of "禮拜一到禮拜三", or none when that is more than a week.
    private static func days(from start: PlanDay, to end: SpokenDate) -> [PlanDay] {
        let length =
            switch end.kind {
            case .weekday(let weekday): (weekday - start.weekday + 7) % 7
            default: end.day.map(start.days(until:))
            }
        guard let length, (1...7).contains(length) else { return [] }
        return (0...length).map(start.adding(days:))
    }

    private static func choices(
        _ plain: PlanDay?, _ carried: [PlanDay?], today: PlanDay
    ) -> [PlanDay]? {
        let other = carried.compactMap(\.self).first { $0 >= today && $0 != plain }
        return other.map { [plain, $0].compactMap(\.self) }
    }

    /// "二十號" answered by "禮拜六喔？" or "那天是禮拜六". "那禮拜六呢？" is another day.
    private func dayBefore(_ spoken: SpokenDate, weekday: Int, in text: String) -> PlanDay? {
        let before = text[..<spoken.range.lowerBound]
        let isAbout =
            before.contains(/(?:那天|號)[^，,。？?]{0,3}是$/)
            || before.allSatisfy { "喔哦嗯啊欸，, ".contains($0) }
                && text[spoken.range.upperBound...].prefixMatch(of: /[喔哦嗎耶欸對]/) != nil
        return isAbout ? lastDates.last { $0.weekday == weekday } : nil
    }

    private func sameDay(
        _ a: SpokenDate, _ b: SpokenDate, in text: String, today: PlanDay
    ) -> PlanDay? {
        let (date, weekday) = a.isDate ? (a, b) : (b, a)
        guard case .weekday(let weekday) = weekday.kind, date.isDate,
            a.range.upperBound <= b.range.lowerBound,
            text[a.range.upperBound..<b.range.lowerBound].wholeMatch(of: /[，, 的是喔哦啊欸就那天剛好]*/)
                != nil
        else { return nil }
        guard case .number(let number) = date.kind else {
            return date.day.flatMap { $0.weekday == weekday ? $0 : nil }
        }
        return [
            month?.day.inMonth(offset: 0, day: number), date.day,
            today.inMonth(offset: 1, day: number),
        ].compactMap(\.self).first { $0 >= today && $0.weekday == weekday }
    }

    /// - Parameter carried: What was taken from the words before, if anything.
    private mutating func remember(_ spoken: SpokenDate, as carried: [PlanDay]?) {
        switch spoken.kind {
        // While both weeks are possible, the named one goes on counting.
        case .weekday:
            let days = carried ?? [spoken.day].compactMap(\.self)
            if days.count == 1 {
                weekdays.append((days[0], line, false))
            } else {
                week?.line = line
            }
        case .number:
            let days = carried ?? [spoken.day].compactMap(\.self)
            if days.count == 1 { dates.append((days[0], line)) } else { month?.line = line }
        case .weekdayInWeek:
            weekdays += [spoken.day].compactMap(\.self).map { ($0, line, spoken.isEither) }
        case .date:
            guard let day = spoken.day else { break }
            dates.append((day, line))
            month = (day.inMonth(offset: 0, day: 1) ?? day, line)
        case .other: break
        }
    }
}

extension SpokenDate {
    var isDate: Bool {
        switch kind {
        case .date, .number: true
        case .weekday, .weekdayInWeek, .other: false
        }
    }

    /// "禮拜五" without a week.
    fileprivate var isWeekday: Bool {
        if case .weekday = kind { true } else { false }
    }
}
