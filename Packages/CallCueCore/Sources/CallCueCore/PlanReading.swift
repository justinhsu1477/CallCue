import Foundation

/// Every day and time that the words of a call name for one plan. Which of them was agreed is for
/// `PlanDraft` to settle.
struct PlanReading {
    let lines: [SpokenLine]
    /// The lines that belong to the plan.
    let range: ClosedRange<Int>
    private(set) var days: [DayMention] = []
    private(set) var times: [TimeMention] = []
    /// Where a day is named that this code cannot work out.
    private(set) var unread: [(line: Int, range: Range<String.Index>)] = []

    struct DayMention {
        let line: Int
        let day: PlanDay
        let range: Range<String.Index>
        let words: String
        /// "下午" in "禮拜天下午", when no hour follows.
        let period: String?
        var isEither = false
        /// "往後一個禮拜" is counted from a day that was named, not from another shift.
        var isShift = false
    }

    struct TimeMention {
        let line: Int
        let readings: [ClockTime]
        let range: Range<String.Index>
        let words: String
        var isShift = false
    }

    var nearDays: [DayMention] { days.filter { range.contains($0.line) } }
    var nearTimes: [TimeMention] { times.filter { range.contains($0.line) } }

    /// - Parameter isAlone: Leaves out what other lines name, when they are about another plan with
    ///   the same title.
    init(_ lines: [SpokenLine], range: ClosedRange<Int>, isAlone: Bool) {
        self.lines = lines
        self.range = range
        readDays()
        readTimes()
        if isAlone {
            days = nearDays
            times = nearTimes
        }
        unread.removeAll { !range.contains($0.line) }
    }

    private mutating func readDays() {
        for (index, line) in lines.enumerated() {
            for spoken in line.days {
                guard let day = spoken.day else {
                    if spoken.isUnread { unread.append((index, spoken.range)) }
                    continue
                }
                days.append(
                    .init(
                        line: index, day: day, range: spoken.range,
                        words: String(line.text[spoken.range]),
                        period: line.period(after: spoken.range.upperBound),
                        isEither: spoken.isEither))
            }
            for shift in line.shifts where shift.days != 0 {
                let base = days.last {
                    (shift.isNeighbour || range.contains($0.line) && !$0.isShift)
                        && ($0.line < index || $0.range.upperBound <= shift.range.lowerBound)
                }
                guard let base else {
                    if shift.isNeighbour { unread.append((index, shift.range)) }
                    continue
                }
                guard shift.isNeighbour || range.contains(index) else { continue }
                let end = shift.isNeighbour ? shift.range.upperBound : line.text.endIndex
                let words = String(line.text[shift.range.lowerBound..<end])
                days += days.filter { $0.line == base.line && $0.range == base.range }.map {
                    .init(
                        line: index, day: $0.day.adding(days: shift.days),
                        range: shift.range, words: words,
                        period: line.period(after: shift.range.upperBound), isShift: true)
                }
            }
        }
        // "週末" followed by "禮拜六好了" is Saturday.
        let all = days
        days.removeAll { mention in
            mention.isEither
                && all.contains { twin in
                    twin.line == mention.line && twin.range == mention.range
                        && all.contains { !$0.isEither && $0.day == twin.day }
                }
        }
    }

    private mutating func readTimes() {
        let spoken = lines.enumerated().flatMap { index, line in
            line.times.filter { !$0.isBusy }.map { (line: index, time: $0) }
        }
        let hasOthers = spoken.contains { !$0.time.isDoubtful && range.contains($0.line) }
        // "四點以後都可以" is only a limit once "那五點" follows.
        func isPassedLimit(_ limit: SpokenTime, at index: Int) -> Bool {
            guard limit.limit != nil else { return false }
            return spoken.contains { line, time in
                line > index && range.contains(line) && time.limit == nil && !time.isDoubtful
                    && limit.allows(time)
            }
        }
        for (index, line) in lines.enumerated() {
            for (_, time) in spoken.filter({ $0.line == index })
            where !(time.isDoubtful && hasOthers) && !isPassedLimit(time, at: index) {
                times.append(
                    .init(
                        line: index,
                        readings: hours(of: time, at: index, spoken: spoken).map {
                            ClockTime(hour: $0, minute: time.minute)
                        },
                        range: time.range, words: String(line.text[time.range])))
            }
            for shift in line.shifts where shift.minutes != 0 {
                let base = times.last {
                    range.contains($0.line) && !$0.isShift
                        && ($0.line < index || $0.range.upperBound <= shift.range.lowerBound)
                }
                guard range.contains(index), let base else { continue }
                let start = shift.range.lowerBound
                times.append(
                    .init(
                        line: index,
                        readings: base.readings.compactMap { $0.adding(minutes: shift.minutes) },
                        range: shift.range, words: String(line.text[start...]),
                        isShift: true))
            }
        }
    }

    /// The days that a word at this place is about: those named last. Several when their words leave
    /// it open.
    func daysInForce(_ line: Int, before index: String.Index? = nil) -> Set<PlanDay> {
        let last = days.last { day in
            day.line < line || day.line == line && index.map { day.range.lowerBound < $0 } ?? true
        }
        guard let last else { return [] }
        return Set(days.filter { $0.line == last.line && $0.range == last.range }.map(\.day))
    }

    /// An hour without a period takes the one spoken with the day or the same hour, so
    /// "禮拜五晚上" answered by "好，七點" is 19:00. Otherwise it keeps the period of the time before
    /// it. A period spoken for another day says nothing about this one: after "禮拜五晚上十點",
    /// "禮拜六九點" can be either. When the words disagree, both readings stay.
    private func hours(
        of time: SpokenTime, at index: Int, spoken: [(line: Int, time: SpokenTime)]
    ) -> [Int] {
        let open = PlanTime.hours(time.hour, period: time.period)
        guard time.period == nil, open.count > 1 else { return open }
        let line = lines[index]
        let moves = line.text.contains(/改|換|還是|一樣|提早|提前|延|早一點|晚一點|太[早晚]|^[^，,]{0,3}那/)
        let own = daysInForce(index, before: time.range.lowerBound)
        let namesDay = days.contains { $0.line == index } && !line.text.contains(/改|換|一樣/)
        func isOtherDay(_ days: Set<PlanDay>) -> Bool {
            !days.isEmpty && !own.isEmpty && days.isDisjoint(with: own)
        }
        let near = spoken.filter { range.contains($0.line) }
        let withDay = nearDays.filter { !namesDay || !isOtherDay([$0.day]) }.compactMap {
            lines[$0.line].period(after: $0.range.upperBound, for: time.hour)
        }
        let sameHour = near.filter {
            $0.time.hour == time.hour
                && !(namesDay && isOtherDay(daysInForce($0.line, before: $0.time.range.lowerBound)))
        }.compactMap(\.time.period)
        let agreed = Set((withDay + sameHour).map { PlanTime.hours(time.hour, period: $0) })
        if let only = agreed.first { return agreed.count == 1 ? only : open }

        // "早上可以" answered by "那九點".
        let offer = (range.lowerBound...max(index, range.lowerBound)).last {
            lines[$0].offeredPeriod != nil
        }
        if let offer, let offered = lines[offer].offeredPeriod,
            PlanTime.isUsual(hour: time.hour, period: offered),
            !near.contains(where: { $0.time.period != nil }), !isOtherDay(daysInForce(offer))
        {
            return PlanTime.hours(time.hour, period: offered)
        }
        let before = near.last {
            $0.time.period != nil
                && ($0.line < index
                    || $0.line == index && $0.time.range.upperBound <= time.range.lowerBound)
        }
        guard let before, let period = before.time.period,
            PlanTime.isUsual(hour: time.hour, period: period),
            !namesDay
                || !isOtherDay(daysInForce(before.line, before: before.time.range.lowerBound))
        else { return open }
        // "早上九點開會，七點吃飯" does not mean seven in the morning, unless something moves.
        let isMorning = PlanTime.hours(9, period: period) == [9]
        return isMorning && !moves ? open : PlanTime.hours(time.hour, period: period)
    }
}
