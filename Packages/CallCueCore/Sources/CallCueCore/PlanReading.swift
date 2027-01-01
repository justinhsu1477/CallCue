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
        /// The words speak against it or leave open whether it is about the plan, as "隔天" in
        /// "隔天還要上班". The model may still pick it, and the user is then asked.
        var isWeak = false
    }

    struct TimeMention {
        let line: Int
        let readings: [ClockTime]
        let range: Range<String.Index>
        let words: String
        var isShift = false
        /// As for a day: "昨天看到晚上十一點" or "我可能會晚十分鐘".
        var isWeak = false
        /// The only day that it can be for, as tomorrow in "我明天要考試，早上九點".
        var onlyDay: PlanDay?
    }

    /// The days named for the plan. The weak ones only count when there is no other.
    var nearDays: [DayMention] {
        let near = days.filter { range.contains($0.line) }
        let clear = near.filter { !$0.isWeak }
        return clear.isEmpty ? near : clear
    }

    var nearTimes: [TimeMention] {
        let near = times.filter { range.contains($0.line) }
        let clear = near.filter { !$0.isWeak }
        return clear.isEmpty ? near : clear
    }

    /// Every two characters of the plan's title that stand together.
    private let titleWords: [String]

    /// - Parameter isAlone: Leaves out what other lines name, when they are about another plan with
    ///   the same title.
    init(
        _ lines: [SpokenLine], range: ClosedRange<Int>, titleWords: [String], isAlone: Bool
    ) {
        self.titleWords = titleWords
        self.lines = lines
        self.range = range
        readDays()
        readTimes()
        if isAlone {
            days.removeAll { !range.contains($0.line) }
            times.removeAll { !range.contains($0.line) }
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
                        isEither: spoken.isEither, isWeak: isAside(spoken, in: line)))
            }
            for shift in line.shifts where shift.days != 0 {
                let base = days.last {
                    (shift.isNeighbour || range.contains($0.line)) && !$0.isShift
                        && ($0.line < index || $0.range.upperBound <= shift.range.lowerBound)
                }
                let end = shift.isNeighbour ? shift.range.upperBound : line.text.endIndex
                let words = String(line.text[shift.range.lowerBound..<end])
                // "那就隔天" takes up what someone said before.
                let isTakenUp =
                    line.text.contains(/^(?:[喔哦嗯啊欸，, ]*[好行可對]|那)/)
                    && days.contains { $0.isShift && $0.line < index && $0.words == words }
                let isWeak =
                    !isTakenUp
                    && (shift.isNeighbour
                        ? !shift.isDay(ofPlanWith: titleWords, in: line) : !shift.isMove(in: line))
                guard let base else {
                    if shift.isNeighbour, !isWeak { unread.append((index, shift.range)) }
                    continue
                }
                guard shift.isNeighbour || range.contains(index) else { continue }
                days += days.filter { $0.line == base.line && $0.range == base.range }.map {
                    .init(
                        line: index, day: $0.day.adding(days: shift.days), range: shift.range,
                        words: words, period: line.period(after: shift.range.upperBound),
                        isShift: true, isWeak: isWeak)
                }
            }
        }
        settleOffers()
        let clear = Set(days.filter { !$0.isWeak }.map(\.day))
        // "那禮拜四好了，禮拜三會下雨" settles on Thursday.
        days.removeAll { day in
            day.isWeak && clear.contains(day.day)
                && lines[day.line].text[..<day.range.lowerBound].contains(/好了|吧|那就/)
        }
        for index in days.indices where clear.contains(days[index].day) {
            days[index].isWeak = false
        }
    }

    /// Whether a day is only named for what happens then or for the way back, as in "我後天要考試",
    /// "今天好冷喔" and "禮拜天回來". In "我禮拜六要去台北，順便看展" it is the day of the plan "看展".
    private func isAside(_ day: SpokenDate, in line: SpokenLine) -> Bool {
        let clause = line.clause(around: day.range)
        let next = line.days.first { $0.range.lowerBound >= day.range.upperBound }
        let rest = line.text[day.range.upperBound..<(next?.range.lowerBound ?? line.text.endIndex)]
        let isReturn =
            rest.contains(/^[^，,。沒不]{0,8}?(?:回(?:來|到?家|程)|起(?:來|床))/) && !rest.contains("接")
            && !clause.contains("嗎")
        let isReason =
            rest.contains(
                /^[^，,。沒不]{0,5}?(?:要(?!不)|有(?!空|時間)|會(?:下雨|塞車|很)|[好很真][忙累冷熱煩])/)
            && !rest.contains(/[嗎呢吧]|[^喔哦啊][？?]/)
            && !SpokenReply(String(rest)).agrees
        return (isReturn || isReason)
            && !titleWords.contains { clause.contains($0) || rest.contains($0) }
    }

    /// "週末" followed by "禮拜六好了" is Saturday, and followed by "禮拜六不行" it is Sunday.
    private mutating func settleOffers() {
        let offers = days.filter(\.isEither)
        let named = days.filter { day in !day.isEither && offers.contains { $0.day == day.day } }
        func isRefusal(_ day: DayMention) -> Bool {
            offers.contains { $0.day == day.day && refuses(day, offeredIn: $0.line) }
        }
        // The last word about a day counts. "禮拜六早上不行" leaves the afternoon.
        let refused = Set(named.map(\.day)).filter { day in
            named.last { $0.day == day }.map { $0.period == nil && isRefusal($0) } ?? false
        }
        let taken = Set(named.filter { !isRefusal($0) }.map(\.day)).subtracting(refused)
        // The model likes to pick a day that was refused. After "那就另外一天" or "那就禮拜六" it is no
        // choice.
        let settled =
            [
                lines.lastIndex { $0.text.contains(/另外?一天|其[他它]天?都/) },
                named.last { !refused.contains($0.day) }?.line,
            ].compactMap(\.self).max() ?? -1
        days = days.filter { day in
            guard day.isEither else { return !refused.contains(day.day) || day.line > settled }
            return !refused.contains(day.day)
                && !offers.contains {
                    $0.line == day.line && $0.range == day.range && taken.contains($0.day)
                }
        }
    }

    /// Whether the words after a day speak against it. A mere reason only does so after the offer.
    private func refuses(_ day: DayMention, offeredIn offer: Int) -> Bool {
        let line = lines[day.line]
        let next = line.days.first { $0.range.lowerBound >= day.range.upperBound }
        let end = next?.range.lowerBound ?? line.text.endIndex
        let words = SpokenReply(String(line.text[day.range.upperBound..<end]))
        return words.declines || offer < day.line && (words.givesReason || day.isWeak)
    }

    private mutating func readTimes() {
        let spoken = lines.enumerated().flatMap { index, line in
            line.times.filter { !isElsewhere($0, at: index) }.map { (line: index, time: $0) }
        }
        let hasOthers = spoken.contains {
            !$0.time.isDoubtful && range.contains($0.line) && !isOver($0.time, in: lines[$0.line])
        }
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
                let aside = aside(of: time, at: index)
                times.append(
                    .init(
                        line: index,
                        readings: hours(of: time, at: index, spoken: spoken).map {
                            ClockTime(hour: $0, minute: time.minute)
                        },
                        range: time.range, words: String(line.text[time.range]),
                        isWeak: isOver(time, in: line) || aside != nil, onlyDay: aside))
            }
            for shift in line.shifts where shift.minutes != 0 {
                let base = times.last {
                    range.contains($0.line) && !$0.isShift && !$0.isWeak
                        && ($0.line < index || $0.range.upperBound <= shift.range.lowerBound)
                }
                guard range.contains(index), let base else { continue }
                // "早一個小時" from 00:30 is the day before, so nothing is left of it.
                let readings = base.readings.compactMap { $0.adding(minutes: shift.minutes) }
                guard !readings.isEmpty else { continue }
                times.append(
                    .init(
                        line: index, readings: readings,
                        range: shift.range, words: String(line.text[shift.range.lowerBound...]),
                        isShift: true, isWeak: !shift.isMove(in: line)))
            }
        }
        // "晚兩個小時？" answered by "好，十二點" is confirmed.
        let clear = times.filter { !$0.isWeak }.map(\.readings)
        for index in times.indices where times[index].isShift {
            let choice = TimeChoice(readings: times[index].readings)
            if clear.contains(where: choice.matches) { times[index].isWeak = false }
        }
    }

    /// The day that an hour belongs to in "我明天要考試，早上九點", when the plan may be on another one.
    /// An hour that only follows later, as in "我明天要考試", "幾點？", "九點", may also be the plan's once
    /// its day or its title was named.
    private func aside(of time: SpokenTime, at index: Int) -> PlanDay? {
        let day = days.last {
            $0.line < index
                || $0.line == index && $0.range.upperBound <= time.range.lowerBound
        }
        guard let day, day.isWeak, let own = nearDays.first(where: { !$0.isWeak }) else {
            return nil
        }
        if day.line == index {
            let between = lines[index].text[day.range.upperBound..<time.range.lowerBound]
            return between.contains(/你|我們/) ? nil : day.day
        }
        let isNamed = lines[day.line...index].contains {
            titleWords.contains(where: $0.text.contains)
        }
        return own.line > index && !isNamed ? day.day : nil
    }

    /// Whether the plan begins when something else opens or ends, as in "那開門就去" and "可以來接我嗎？".
    var isRightAfter: Bool {
        lines[range].contains {
            $0.text.contains(/開門就去|[來去我要幫][^，,。？?！!]{0,4}[接載][^，,。？?！!]{0,6}[嗎？?]/)
        }
    }

    /// Whether an hour is no choice for the plan. After a yes or a "but", "我四點要開會" and "他九點以前都在"
    /// tell what else happens. Alone, "我九點要開會，載我去" may tell the hour of the plan.
    private func isElsewhere(_ time: SpokenTime, at index: Int) -> Bool {
        if isRightAfter { return false }
        let line = lines[index]
        // "九點" answers "它開到幾點？".
        if index > 0, line.times.first?.range == time.range,
            case let question = lines[index - 1].text, let asked = question.ranges(of: "幾點").last,
            SpokenTime.isElsewhere(
                before: question[..<asked.lowerBound], after: question[asked.upperBound...])
        {
            return true
        }
        let clause = line.clause(around: time.range)
        let after = line.text[time.range.upperBound..<max(time.range.upperBound, clause.endIndex)]
        let isBeside =
            after.contains(
                /^(?:[要得]去?(?:開會|上班|上課|考試|接小孩|回家)|還?有(?:事|課|約|個會)|以前(?:都在|[要得]?[回到]家)|就?[要得]先(?:走|離開))/
            ) || clause.contains(/垃圾車|[^我們]每(?:天|晚|個?(?:禮拜|星期|週|周))/)
        return time.isElsewhere
            || isBeside && !titleWords.contains(where: clause.contains)
                && line.text[..<time.range.lowerBound]
                    .contains(/^[喔哦嗯啊, ，]*(?:好|可以)[啊喔的呀，,。]|不過|可是|但/)
                && line.days.allSatisfy {
                    $0.day == nil || $0.range.lowerBound > time.range.lowerBound
                }
    }

    /// Whether an hour belongs to a day that has passed, as in "昨天加班到晚上十點".
    private func isOver(_ time: SpokenTime, in line: SpokenLine) -> Bool {
        let clause = line.clause(around: time.range)
        let day = line.days.last {
            $0.range.lowerBound >= clause.startIndex && $0.range.upperBound <= time.range.lowerBound
        }
        return day.map { $0.day == nil && !$0.isUnread } ?? false
    }

    /// The days that a word at this place is about: those named last. Several when their words leave
    /// it open, none when that day has passed, and nil when no day was named.
    func daysInForce(_ line: Int, before index: String.Index? = nil) -> Set<PlanDay>? {
        // "今天晚上好冷喔" is about today, but what follows it may be about the plan again.
        let last = days.last { day in
            day.line < line && !day.isWeak
                || day.line == line && !(day.isWeak && day.isShift)
                    && index.map { day.range.lowerBound < $0 } ?? true
        }
        let isOver = (0...line).last { !lines[$0].days.isEmpty }.map { named in
            let day = lines[named].days.last { day in
                named < line || index.map { day.range.lowerBound < $0 } ?? true
            }
            guard let day, day.day == nil else { return false }
            return last.map { $0.line < named || $0.range.lowerBound < day.range.lowerBound }
                ?? true
        }
        if isOver ?? false { return [] }
        guard let last else { return nil }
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
        let moves = line.text.contains(/改|換|還是|不然|一樣|提早|提前|延|早一點|晚一點|太[早晚]|^[^，,]{0,3}那/)
        let own = daysInForce(index, before: time.range.lowerBound)
        let namesDay = days.contains { $0.line == index } && !line.text.contains(/改|換|一樣/)
        func isOtherDay(_ days: Set<PlanDay>?) -> Bool {
            guard let days, let own else { return false }
            return days.isDisjoint(with: own)
        }
        // An evening that has passed never counts, one of another day not when this line names a day or
        // the last day came with a part of its own, as in "那禮拜天中午好了".
        let hasOwnPart = days.last { !$0.isWeak && $0.line < index }?.period != nil
        func isApart(_ days: Set<PlanDay>?) -> Bool {
            isOtherDay(days) && (namesDay || hasOwnPart || days == [])
        }
        // An evening of another day only decides when the plan moved from there to this one.
        func decides(_ days: Set<PlanDay>?, from line: Int) -> Bool {
            !isOtherDay(days)
                || lines[min(line, index)...max(line, index)].dropFirst().contains {
                    $0.mayMove || $0.isAlternative || $0.text.contains("一樣")
                        || $0.shifts.contains { !$0.isNeighbour }
                }
        }
        let near = spoken.filter { range.contains($0.line) }
        let named =
            nearDays.map {
                (
                    line: $0.line, days: [$0.day] as Set<PlanDay>?,
                    period: lines[$0.line].period(after: $0.range.upperBound, for: time.hour)
                )
            }
            + range.flatMap { line in
                // "他們早上十點開，我們十點去" is ten in the morning as well.
                lines[line].times.filter { $0.hour == time.hour }.map {
                    (
                        line: line, days: daysInForce(line, before: $0.range.lowerBound),
                        period: $0.period
                    )
                }
            }
        let parts = named.filter { $0.period != nil && !isApart($0.days) }
        let agreed = Set(parts.map { PlanTime.hours(time.hour, period: $0.period) })
        if parts.contains(where: { decides($0.days, from: $0.line) }), let only = agreed.first {
            return agreed.count == 1 ? only : open
        }

        // "早上可以" answered by "那九點".
        let offer = (range.lowerBound...max(index, range.lowerBound)).last {
            lines[$0].offeredPeriod != nil
        }
        if let offer, let offered = lines[offer].offeredPeriod,
            PlanTime.isUsual(hour: time.hour, period: offered),
            !near.contains(where: { $0.time.period != nil && $0.line >= offer }),
            !isOtherDay(daysInForce(offer))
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
            case let days = daysInForce(before.line, before: before.time.range.lowerBound),
            !isApart(days), decides(days, from: before.line)
        else { return open }
        // "早上九點開會，七點吃飯" does not mean seven in the morning, unless something moves.
        let isMorning = PlanTime.hours(9, period: period) == [9]
        return isMorning && !moves ? open : PlanTime.hours(time.hour, period: period)
    }
}
