import Foundation

/// Every day and time that the words of a call name for one plan. Which of them was agreed is for
/// `PlanDraft` to settle.
struct PlanReading {
    let lines: [SpokenLine]
    /// The lines that belong to the plan.
    let range: ClosedRange<Int>
    private(set) var days: [DayMention] = []
    /// Every hour, for the question to the model. With fewer in it, more plans come back as called off.
    private(set) var allTimes: [TimeMention] = []
    /// The hours that may be the plan's.
    var times: [TimeMention] { allTimes.filter { !$0.isElsewhere } }
    /// The days that the plan moved from: those of "這個週末" that somebody refused, and the last one before
    /// "改禮拜五". "晚上" said with one still counts, also when it is no choice, as in "我禮拜四晚上要加班".
    private(set) var refusedDays: [DayMention] = []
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
        /// The only day that it can be for, as tomorrow in "我明天要考試，早上九點", or several when "禮拜四" may be
        /// this week or the next. It is not weak, because the model would then be asked for the hour as
        /// well, and answers that longer question with tomorrow.
        var onlyDays: Set<PlanDay>?
        /// The hour of something else, as in "他們開到九點". The user only sees it when the model picks it
        /// beside one of the plan's own.
        var isElsewhere = false
        /// "我八點才有空" and "八點以後" only limit the hour.
        var isLimit = false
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
    /// Whether somebody is fetched or brought home, or they help to close. The hour when something ends
    /// may then be the one that counts.
    private let waitsForEnd: Bool

    /// - Parameter isAlone: Leaves out what other lines name, when they are about another plan with
    ///   the same title.
    init(
        _ lines: [SpokenLine], range: ClosedRange<Int>, titleWords: [String],
        waitsForEnd: Bool, isAlone: Bool
    ) {
        self.titleWords = titleWords
        self.waitsForEnd = waitsForEnd
        self.lines = lines
        self.range = range
        readDays()
        readTimes()
        if isAlone {
            days.removeAll { !range.contains($0.line) }
            allTimes.removeAll { !range.contains($0.line) }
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
        refusedDays += zip(days, days.dropFirst())
            .filter { range.contains($0.line) && isMove($1) }.map(\.0)
    }

    /// Whether a day is only named for what happens then or for the way back, as in "我後天要考試",
    /// "今天好冷喔" and "禮拜天回來". It is the day of the plan in "我禮拜六要去台北，順便看展" for "看展", and
    /// in "禮拜六我要去陽明山，歡迎你來", which invites.
    private func isAside(_ day: SpokenDate, in line: SpokenLine) -> Bool {
        let clause = line.clause(around: day.range)
        let next = line.days.first { $0.range.lowerBound >= day.range.upperBound }
        let rest = line.text[day.range.upperBound..<(next?.range.lowerBound ?? line.text.endIndex)]
        // "禮拜天回來" is the way back once the trip was named with a day of its own. For "去車站等你" it
        // may be the day that counts.
        let isReturn =
            rest.contains(/^[^，,。沒不]{0,8}?(?:回(?:來|到?家|程)|起(?:來|床))/)
            && lines.contains { line in
                line.days.contains {
                    titleWords.contains(where: line.clause(around: $0.range).contains)
                }
            }
        return (isReturn || SpokenReply(String(rest)).isRemark)
            && !titleWords.contains { clause.contains($0) || rest.contains($0) }
    }

    /// "週末" followed by "禮拜六好了" is Saturday, and followed by "禮拜六不行" it is Sunday.
    private mutating func settleOffers() {
        let offers = days.filter(\.isEither)
        // "禮拜天要早點回來" leaves open when they go, unless coming back is the plan.
        days = days.filter { day in
            day.isEither
                || !words(after: day).contains(/^[早上下晚午要點]*回(?:來|到?家|程)/)
                || !offers.contains { $0.day == day.day && !lines[$0.line].text.contains("回") }
        }
        let named = days.filter { day in !day.isEither && offers.contains { $0.day == day.day } }
        // "那就另外一天" and "其他天都可以" take a day that nobody named.
        func takesOther(after day: DayMention) -> Bool {
            lines[day.line].text.contains(/其[他它]天都[可行]/)
                || lines.dropFirst(day.line + 1).first.map {
                    $0.text.contains(/那[^，,。？?！!]{0,3}另外?一天(?!再)/)
                } ?? false
        }
        // "禮拜六會下雨" only speaks against Saturday when they then take another day. Otherwise it may tell
        // which day it is, as "禮拜六要早點出門" does.
        func refuses(_ day: DayMention) -> Bool {
            let words = SpokenReply(String(words(after: day)))
            return words.declines || (words.givesReason || day.isWeak) && takesOther(after: day)
        }
        // The last word about a day counts. "禮拜六早上不行" leaves the afternoon.
        let refused = Set(named.map(\.day)).filter { day in
            named.last { $0.day == day }.map { $0.period == nil && refuses($0) } ?? false
        }
        let taken = Set(named.filter { !refuses($0) }.map(\.day)).subtracting(refused)
        // The model likes to pick a day that was refused. After "那就另外一天" or "那就禮拜六" it is no
        // choice.
        let settled = named.last { !refused.contains($0.day) }?.line ?? -1
        refusedDays = named.filter { refused.contains($0.day) && range.contains($0.line) }
        days = days.filter { day in
            guard day.isEither else {
                return !refused.contains(day.day) || day.line > settled && !takesOther(after: day)
            }
            return !refused.contains(day.day)
                && !offers.contains {
                    $0.line == day.line && $0.range == day.range && taken.contains($0.day)
                }
        }
    }

    /// The words after a day, up to the next one or "其他天都可以".
    private func words(after day: DayMention) -> Substring {
        let line = lines[day.line]
        let next = line.days.first { $0.range.lowerBound >= day.range.upperBound }
        let rest = line.text[day.range.upperBound..<(next?.range.lowerBound ?? line.text.endIndex)]
        return rest[..<(rest.firstRange(of: /其[他它]天/)?.lowerBound ?? rest.endIndex)]
    }

    private mutating func readTimes() {
        // Whoever is fetched may mean "三點才下課".
        var all = lines.enumerated().flatMap { index, line in
            line.times.filter { waitsForEnd || !$0.isBusy }.map { (line: index, time: $0) }
        }
        // "七點太早，八點好不好？" stays in the evening of "晚上七點". When nothing told the part of the day where
        // the seven was named first, it is in the morning.
        for index in all.indices where all[index].time.isTooEarly {
            let period = all[index].time.period
            all[index].time.period = nil
            let last = all[..<index].last { range.contains($0.line) }
            let early = all.first { range.contains($0.line) && $0.time.hour == last?.time.hour }
            let (line, time) = early ?? all[index]
            if hours(of: time, at: line, spoken: all, takesRemarks: false).count > 1 {
                all[index].time.period = period
            }
        }
        let own = all.filter { !isElsewhere($0.time, at: $0.line) }
        let hasOthers = own.contains { line, time in
            range.contains(line) && !time.isDoubtful && !isOver(time, in: lines[line])
        }
        func readings(_ time: SpokenTime, at index: Int) -> [ClockTime] {
            hours(of: time, at: index, spoken: all).map { ClockTime(hour: $0, minute: time.minute) }
        }
        // "四點以後都可以" is only a limit once "那五點" follows, and "六點才有空" also after "晚上七點？".
        func isPassedLimit(_ limit: SpokenTime, at index: Int) -> Bool {
            guard limit.limit != nil else { return false }
            return own.contains { line, time in
                guard range.contains(line), time.limit == nil, !time.isDoubtful else {
                    return false
                }
                if line > index { return limit.allows(time) }
                let (early, free) = (readings(time, at: line), readings(limit, at: index))
                return limit.limit == .free && line < index && early.count == free.count
                    && zip(early, free).allSatisfy { $0 >= $1 }
            }
        }
        for (index, line) in lines.enumerated() {
            for (_, time) in all.filter({ $0.line == index })
            where !(time.isDoubtful && hasOthers) && !isPassedLimit(time, at: index) {
                allTimes.append(
                    .init(
                        line: index, readings: readings(time, at: index), range: time.range,
                        words: String(line.text[time.range]),
                        isWeak: isOver(time, in: line), onlyDays: aside(of: time, at: index),
                        isElsewhere: isElsewhere(time, at: index), isLimit: time.limit != nil))
            }
            for shift in line.shifts where shift.minutes != 0 {
                let before = times.filter {
                    range.contains($0.line) && !$0.isShift && !$0.isWeak
                        && ($0.line < index || $0.range.upperBound <= shift.range.lowerBound)
                }
                // "我八點才有空" tells why "那延後一個小時" and not from where.
                let base = before.last { !$0.isLimit } ?? before.last
                guard range.contains(index), let base else { continue }
                // "早一個小時" from 00:30 is the day before, so nothing is left of it.
                let readings = base.readings.compactMap { $0.adding(minutes: shift.minutes) }
                guard !readings.isEmpty else { continue }
                allTimes.append(
                    .init(
                        line: index, readings: readings,
                        range: shift.range, words: String(line.text[shift.range.lowerBound...]),
                        isShift: true, isWeak: !shift.isMove(in: line)))
            }
        }
        // "晚兩個小時？" answered by "好，十二點" is confirmed.
        let clear = times.filter { !$0.isWeak }.map(\.readings)
        for index in allTimes.indices where allTimes[index].isShift {
            let choice = TimeChoice(readings: allTimes[index].readings)
            if clear.contains(where: choice.matches) { allTimes[index].isWeak = false }
        }
    }

    /// The day that an hour belongs to in "我明天要考試，早上九點", when the plan may be on another one.
    /// An hour that only follows later, as in "我明天要考試", "幾點？", "九點", may also be the plan's once
    /// its day was named.
    private func aside(of time: SpokenTime, at index: Int) -> Set<PlanDay>? {
        guard let day = days(before: time.range, at: index).last, day.isWeak, !time.followsPastDay,
            let own = nearDays.first(where: { !$0.isWeak })
        else { return nil }
        let only = Set(days.filter { $0.line == day.line && $0.range == day.range }.map(\.day))
        if day.line == index {
            // "禮拜天三點回來" and "禮拜五要開會，下午兩點" are for that day. "那六點" comes back to the plan, and so does
            // the hour in "隔天要上班，六點好不好". A line that speaks against the plan, as "我禮拜六要考試，六點先吃"
            // may, often does too.
            let between = lines[index].text[day.range.upperBound..<time.range.lowerBound]
            if between.isEmpty
                || !day.isShift && !lines[index].mayMove
                    && !between.contains(/我們|所以|那(?:就|$)/)
            {
                return only
            }
        }
        return own.line > index ? only : nil
    }

    /// The days that were named before an hour.
    private func days(before hour: Range<String.Index>, at line: Int) -> [DayMention] {
        days.filter { $0.line < line || $0.line == line && $0.range.upperBound <= hour.lowerBound }
    }

    /// Whether a plan on these days may take over an hour that was said for another day. It may when it moves,
    /// as in "後天好不好？", and not when it only begins after that hour, as in "加油，禮拜六去爬山？". It also may when
    /// the hour can hold on other days: "明天早上十點有團" names nobody, and "禮拜六也有" or "每天都有" says so.
    /// "我明天早上九點有課" does not. Once the plan has its day, such an hour only counts when it is for both, as in
    /// "禮拜六跟禮拜天早上十點都有團".
    func mayTakeOver(_ time: TimeMention, on own: Set<PlanDay>) -> Bool {
        let before = days(before: time.range, at: time.line)
        guard let day = before.last else { return false }
        let namesNobody =
            words(after: day).contains(/^(?:[^，,。我你他她]|[我你他她]們)*有/)
            && !lines[day.line].text[..<day.range.lowerBound].contains(/[我你他她爸媽]$/)
        let shared = /每|[也都]有(?![空事])|一樣|[天日末號一二三四五六]也(?!有)/
        let mayHold = namesNobody || lines.contains { $0.text.contains(shared) }
        guard let named = before.last(where: { own.contains($0.day) }) else {
            return mayHold || !begins(on: own)
        }
        return mayHold && named.line == time.line
    }

    /// Whether an hour is no choice for the plan, even when nobody named another. Something that ends often
    /// sets a speaker free, so only these count: the place closes, people sleep where the visit goes, or
    /// somebody has something else to do.
    private func isElsewhere(_ time: SpokenTime, at index: Int) -> Bool {
        let line = lines[index]
        let after = line.text[time.range.upperBound...]
        // "我兒子九點就睡了" limits a visit, and so does "早上五點就醒了". Before a call either may be when they
        // begin, and so may the end of a nap.
        let sleep = after.prefixMatch(
            of: /\s*多?(?:就(起床|起來|醒)[^，,。？?！!]*了|[就要][要會去]*(?:睡|上床))/)
        let isMorning = PlanTime.hours(time.hour, period: time.period).allSatisfy { $0 < 12 }
        let isAsleep =
            sleep.map { $0.output.1 == nil || isMorning } ?? false
            && lines[range].contains {
                $0.text.contains(/[來去到][^，,。？?！!]{0,4}(?:家|[爸媽嬤婆]|[阿外]公)/)
            }
        // An hour that answers "幾點？" is the one of the plan, and one that answers "它開到幾點？" is not.
        let question = lines[..<index].last { $0.speaker != line.speaker }?.text ?? ""
        let asked = line.times.first?.range == time.range ? question.ranges(of: "幾點").last : nil
        let isEnd =
            asked.map {
                SpokenTime.isEnd(
                    before: question[..<$0.lowerBound], after: question[$0.upperBound...])
            } ?? (time.isEnd || isAsleep)
        // "我十點要開會，開完去找你". Without the second half the meeting may be why they go.
        let isFirst =
            after.contains(
                /^(?:[要得](?!下)|還?有)[^，,。？?！!]{0,4}(?:會[^。？?！!]*開完|課[^。？?！!]*(?:上完|下課)|([考接])[^。？?！!]*\1完)[再就]?(?:去找你|過去(?:找你|[，,。！!]|$))/
            )
            && !titleWords.contains(where: line.clause(around: time.range).contains)
        // "不過我六點要回家" is no errand, because after "一起下班？" both leave then.
        let isErrand =
            line.text[..<time.range.lowerBound].contains(/不過|可是|但/)
            && after.contains(/^還?有事(?:[喔欸，,。！!]|$)/)
        // "昨天晚上十點他還在傳訊息" is small talk. "昨天晚上七點你怎麼沒來？" and "昨天晚上十點那場還有票" may name the
        // hour of the plan.
        let isSmallTalk =
            time.followsPastDay
            && PlanTime.hours(time.hour, period: time.period).allSatisfy { $0 >= 22 || $0 < 5 }
            && after.contains(/^[^，,。？?！!]*(?:還[在叫]|才睡)/)
        return time.isPast || isSmallTalk || isFirst || isErrand
            || isEnd && !waitsForEnd && !isTakenUp(time, at: index)
    }

    /// Whether more is said after an hour than "好", "不急" and a goodbye. The two may then go by it, as in
    /// "打烊再搬" and "我準時到", or only a few lines later, as in "他睡了你再來".
    private func isTakenUp(_ time: SpokenTime, at index: Int) -> Bool {
        let isPlain =
            /[好對嗯喔哦啊是哈的謝了啦掰拜欸嗎]+|我?[不沒太知可].{1,3}|那?[就先]這樣.?|再見|了解|[Oo][Kk]/
        let isInTime = /早|急|來得及|夠|太[晚吵]|(?:天|拜.)見/
        // "打烊" still belongs to the hour. What follows it counts with a comma or without.
        let closing =
            /\s*多?(?:以後就?不[能行][^，,。？?！!]*|以前都在家?|[就才要會去]*(?:打烊|收攤|關[門店]?|睡(?:午?覺)?|上床|(?:起床|起來|醒)[^，,。？?！!]*了))?(?:而已)?/
        let rest = String(lines[index].text[time.range.upperBound...].trimmingPrefix(closing))
        return ([rest] + lines[(index + 1)...].map(\.text)).lazy.flatMap(SpokenLine.clauses)
            .contains {
                ($0.contains("等") || $0.wholeMatch(of: isPlain) == nil && !$0.contains(isInTime))
                    && SpokenTime.all(in: String($0), days: []).isEmpty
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

    /// Whether the plan begins in the line that first names one of these days, as in "禮拜六一起去爬山？" after
    /// small talk. "後天好不好？" moves a plan that was there before, and its hour. So does a line that first names
    /// it with another day, as "禮拜四晚上的聚餐改禮拜五" and "聚餐禮拜四我不行，禮拜五呢？".
    private func begins(on own: Set<PlanDay>) -> Bool {
        guard let first = days.first(where: { own.contains($0.day) }), !isMove(first),
            lines.firstIndex(where: { titleWords.contains(where: $0.text.contains) }) == first.line,
            let title = titleWords.lazy.compactMap(lines[first.line].text.firstRange).first
        else { return false }
        let named = days.filter { $0.line == first.line }
        let clause = lines[first.line].clause(around: title)
        let beside =
            named.last {
                $0.range.lowerBound >= clause.startIndex && $0.range.upperBound <= title.lowerBound
            } ?? named.first { $0.range.lowerBound >= title.upperBound } ?? named.last
        return named.contains { $0.range == beside?.range && own.contains($0.day) }
    }

    /// Whether the plan moves to this day, as in "改禮拜五好不好？" and "晚一天".
    private func isMove(_ day: DayMention) -> Bool {
        let line = lines[day.line]
        return line.text[..<day.range.lowerBound].contains(/改|換|延|提早|提前|挪|移/)
            || line.shifts.contains { $0.range == day.range && !$0.isNeighbour }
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
        of time: SpokenTime, at index: Int, spoken: [(line: Int, time: SpokenTime)],
        takesRemarks: Bool = true
    ) -> [Int] {
        let open = PlanTime.hours(time.hour, period: time.period)
        guard time.period == nil, open.count > 1 else { return open }
        let line = lines[index]
        let moves =
            time.isTooEarly
            || line.text.contains(/改|換|還是|一樣|提早|提前|延|早一點|晚一點|太[早晚]|^[^，,]{0,3}那/)
        let own = daysInForce(index, before: time.range.lowerBound)
        let namesDay = days.contains { $0.line == index } && !line.text.contains(/改|換|一樣/)
        func isOtherDay(_ days: Set<PlanDay>?) -> Bool {
            guard let days, let own, days.isEmpty || !own.isEmpty else { return false }
            return days.isDisjoint(with: own)
        }
        // An evening that has passed never counts, one of another day not when this line names a day.
        func isApart(_ days: Set<PlanDay>?) -> Bool {
            isOtherDay(days) && (namesDay || days == [])
        }
        // An evening of another day only decides when the plan moved from there to this one.
        func decides(_ days: Set<PlanDay>?) -> Bool {
            !isOtherDay(days) || !begins(on: own ?? [])
        }
        let near = spoken.filter { range.contains($0.line) }
        let named =
            (nearDays + refusedDays).map {
                (
                    days: [$0.day] as Set<PlanDay>?,
                    period: lines[$0.line].period(after: $0.range.upperBound, for: time.hour)
                )
            }
            + near.filter { $0.time.hour == time.hour }.map {
                (
                    days: daysInForce($0.line, before: $0.time.range.lowerBound),
                    period: $0.time.period
                )
            }
        let parts = named.filter { $0.period != nil && !isApart($0.days) }
        let agreed = Set(parts.map { PlanTime.hours(time.hour, period: $0.period) })
        if parts.contains(where: { decides($0.days) }), let only = agreed.first {
            return agreed.count == 1 ? only : open
        }

        // "早上可以" answered by "那九點". After "早上九點？" it takes a proposal, as "下午可以" is, or "下午呢？" once
        // somebody takes it up. "我晚上都睡不好" is none.
        func isTaken(_ offer: Int) -> Bool {
            lines[offer].movedPeriod != nil
                && (!lines[offer].text.contains(/[呢嗎？?]|好不好|可不可以/)
                    || lines.dropFirst(offer + 1).first?.isAcceptance ?? false)
        }
        let offer = (range.lowerBound...max(index, range.lowerBound)).last {
            lines[$0].offeredPeriod != nil && (takesRemarks || lines[$0].movedPeriod != nil)
        }
        if let offer, let offered = lines[offer].offeredPeriod,
            PlanTime.isUsual(hour: time.hour, period: offered),
            !near.contains(where: {
                $0.time.period != nil && ($0.line >= offer || !isTaken(offer))
            }),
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
            !isApart(days), decides(days)
        else { return open }
        // "早上九點開會，七點吃飯" does not mean seven in the morning, unless something moves.
        let isMorning = PlanTime.hours(9, period: period) == [9]
        return isMorning && !moves ? open : PlanTime.hours(time.hour, period: period)
    }
}
