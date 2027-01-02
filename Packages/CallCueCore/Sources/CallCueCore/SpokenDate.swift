import Foundation

/// A day named in Taiwanese Mandarin, such as "下禮拜三" or "一月三號".
struct SpokenDate {
    /// Nil when the words name a day that has passed, does not exist or cannot be worked out.
    /// Showing no day is better than showing a wrong one.
    let day: PlanDay?
    /// The words that name the day. In "今晚" only "今", because "晚" belongs to the time.
    let range: Range<String.Index>
    /// The words name two days, as "週末" and "明後天" do. They only count when neither is named by
    /// itself.
    var isEither = false
    /// The words name a day that this code cannot work out, as "最後一個禮拜六" does. Another day in
    /// the same words is then no certain answer.
    var isUnread = false
    var kind = Kind.other

    enum Kind: Equatable {
        /// "三月六號" or "下個月六號".
        case date
        /// "六號". The month follows from the words around it.
        case number(Int)
        /// "禮拜六" as days after Monday. The week follows from the words around it.
        case weekday(Int)
        /// "下禮拜六".
        case weekdayInWeek
        case other
    }

    /// Every day named in a line, in the order spoken.
    static func all(in text: String, today: PlanDay) -> [SpokenDate] {
        var context = DayContext()
        return all(in: text, today: today, context: &context)
    }

    /// - Parameter context: What the lines before named, which tells what "六號" can mean.
    static func all(
        in text: String, today: PlanDay, context: inout DayContext
    ) -> [SpokenDate] {
        let weekends = weekends(in: text, today: today)
        let found =
            weekends
            + (relativeDays(in: text, today: today) + weekdays(in: text, today: today)
            + monthDays(in: text, today: today)).filter { day in
                !weekends.contains { $0.range.overlaps(day.range) }
            }
        let sorted = found.sorted { $0.range.lowerBound < $1.range.lowerBound }
            .map { $0.isLeftOut(of: text) ? SpokenDate(day: nil, range: $0.range) : $0 }
        return context.settle(withoutEnds(sorted, in: text), in: text, today: today)
    }

    /// "除了禮拜三", "禮拜三以外" and "禮拜三之前跟我說" name a day on which nothing happens.
    private func isLeftOut(of text: String) -> Bool {
        text[..<range.lowerBound].contains(/(?:除了|過了)$/)
            || text[range.upperBound...].prefixMatch(of: /\s*(?:以外|之外|之前|以前)/) != nil
    }

    /// "禮拜三到禮拜五" is one trip that starts on Wednesday, but "禮拜三到禮拜五都可以" is a choice.
    private static func withoutEnds(_ found: [SpokenDate], in text: String) -> [SpokenDate] {
        found.enumerated().filter { index, spoken in
            index == 0 || !found[index - 1].reaches(spoken, in: text)
                || text[spoken.range.upperBound...]
                    .prefixMatch(of: /.{0,4}(?:都|哪|之間|選|挑|其中)/) != nil
        }.map(\.element)
    }

    /// Whether only a "到" stands between two days.
    func reaches(_ end: SpokenDate, in text: String) -> Bool {
        range.upperBound <= end.range.lowerBound
            && text[range.upperBound..<end.range.lowerBound].wholeMatch(of: /\s*[到至~～–—-]\s*/)
                != nil
    }

    private static func relativeDays(in text: String, today: PlanDay) -> [SpokenDate] {
        text.matches(of: /大*後天|明後天|明天|明(?=[早晚])|今天|今(?=[早晚])|大*前天|昨天|昨(?=[早晚])/).flatMap {
            match -> [SpokenDate] in
            // A day that has passed counts too: "昨天…晚上十點" says nothing about tomorrow's ten.
            if match.output.contains(/[昨前]/) {
                return text[..<match.range.lowerBound].last.map { "以之".contains($0) } ?? false
                    ? [] : [SpokenDate(day: nil, range: match.range)]
            }
            let offsets: [Int]
            switch match.output {
            case "明後天": offsets = [1, 2]
            case "明天", "明": offsets = [1]
            case "今天", "今": offsets = [0]
            default:
                // "以後天氣" and "然後天天" name no day.
                if let before = text[..<match.range.lowerBound].last, "以之最然今往".contains(before) {
                    return []
                }
                offsets = [match.output.count]
            }
            return offsets.map {
                SpokenDate(
                    day: today.adding(days: $0), range: match.range, isEither: offsets.count > 1)
            }
        }
    }

    /// Saturday and Sunday for "這個週末" or "禮拜六日".
    private static func weekends(in text: String, today: PlanDay) -> [SpokenDate] {
        text.matches(of: /(上|下|這|每)?個?(?:(?:禮拜|星期|週|周|拜)六日|[週周]末)/).flatMap {
            match -> [SpokenDate] in
            // "提前一個週末", but not "這一個週末".
            if match.output.0.hasPrefix("個"),
                text[..<match.range.lowerBound].contains(/(?:^|[^上下這那每])[一二兩三四幾哪]$/)
            {
                return []
            }
            let next = today.weekday == 6 ? 6 : 5 - today.weekday
            let saturday: Int? =
                switch match.output.1 {
                case "上", "每": nil
                case "下": 12 - today.weekday
                default: next
                }
            return [0, 1].map { offset in
                SpokenDate(
                    day: saturday.map { today.adding(days: $0 + offset) }, range: match.range,
                    isEither: true, kind: match.output.1 == nil ? .other : .weekdayInWeek)
            }
        }
    }

    private static func weekdays(in text: String, today: PlanDay) -> [SpokenDate] {
        // "下週三點" is next week at three, and "一個禮拜五天" is a number of days. But "禮拜五天氣好"
        // and "禮拜六個人票" name a day. "這禮拜六個人" may be six people, "這禮拜六個人票" is not.
        // "下禮拜天氣不錯" is next week and its weather, "禮拜天氣溫很低" is a Sunday. "下禮拜一起吃飯"
        // is next week together. "拜六" is short for it when the words after it go on from a day.
        // "拜五路財神" and "拜一下" are worship.
        let pattern =
            /(上+|下+|這)?個?(?:禮拜|星期|週|周|拜(?=[一二三四五六](?:$|[，,。？?！!\s早晚我你他她要有沒不可能會想去來到見約吃喝看打爬唱逛泡回出開加休放過上的是就才再還也都那跟和或在好行吧呢嗎啊喔啦欸耶]|中午|下[午班課]|傍晚|凌晨|半夜|大家|一起|拜[一二三四五六]|[0-9一二兩三四五六七八九十]{1,3}[點点])))([二三四五六日1-6]|一(?!起(?![床飛])|定)|天(?!色|氣(?!溫)))(?:(?![點点天次個:])|(?=[點点][心名餐]|天[氣色空亮黑]|個(?:人[票賽秀展]|性|別)))/
        return text.matches(of: pattern).flatMap { match -> [SpokenDate] in
            guard let weekday = weekday(match.output.2) else { return [] }
            let before = text[..<match.range.lowerBound]
            // "去拜拜一早就走" is worship.
            if match.output.0.hasPrefix("拜"), before.hasSuffix("拜") { return [] }
            // "每個禮拜三", "去年禮拜天" and "下個月第一個禮拜三" are not simply the next such day.
            if before.contains(/(?:每|去年的?|前年的?|上次的?|以前)個?$/) {
                return [SpokenDate(day: nil, range: match.range)]
            }
            if before.contains(/(?:第[一二三四五1-5]|最後一?|再|後的|月[底初]?的?|過完[^，,。]{1,6}的)個?$/) {
                return [SpokenDate(day: nil, range: match.range, isUnread: true)]
            }
            // Weeks start on Monday, so "下禮拜天" is the Sunday at the end of next week.
            let current = today.weekday
            func date(_ weekday: Int, _ range: Range<String.Index>, isEither: Bool) -> SpokenDate {
                let offset =
                    switch match.output.1 {
                    // On a Sunday, "這禮拜六" is the coming one, not yesterday.
                    case .some("這"): weekday - current + (current == 6 && weekday < 6 ? 7 : 0)
                    case .some(let prefix) where prefix.hasPrefix("上"):
                        weekday - current - 7 * prefix.count
                    case .some(let prefix): weekday - current + 7 * prefix.count
                    // Without a prefix it is the next such day. Today would be called "今天".
                    case nil: weekday > current ? weekday - current : weekday - current + 7
                    }
                return SpokenDate(
                    day: offset < 0 ? nil : today.adding(days: offset), range: range,
                    isEither: isEither,
                    kind: match.output.1 != nil
                        ? .weekdayInWeek : isEither ? .other : .weekday(weekday))
            }
            // "禮拜五六", "禮拜三或四" and "禮拜一到五". But "禮拜三四點" is a time.
            if let second = text[match.range.upperBound...].prefixMatch(
                of:
                    // "跟一些同學", "跟二姐" and "六福村" name no day. Nor does "到三重".
                    /(?:、|或是?|或者|還是|跟|和|([到至~～–—-](?=.(?:[都哪之其選挑你我早上下晚，,\s]|中午))))?([一二三四五六]|日(?=[都我你哪，,。？?\s]|$))(?![點点個位人月號十天次半起定樣:些般福姐姊哥嫂伯叔舅姨姑樓歲杯隻張件])/
            ),
                let other = self.weekday(second.output.2),
                second.output.0.count > 1 || other == weekday + 1
            {
                if second.output.1 != nil {
                    let end = second.output.2.startIndex..<second.range.upperBound
                    return [
                        date(weekday, match.range, isEither: false),
                        date(other, end, isEither: false),
                    ]
                }
                let range = match.range.lowerBound..<second.range.upperBound
                return [weekday, other].map { date($0, range, isEither: true) }
            }
            return [date(weekday, match.range, isEither: false)]
        }
    }

    private static func monthDays(in text: String, today: PlanDay) -> [SpokenDate] {
        // "三號出口", "二號線" and "一日遊" are no days. In "22到24號" and "八、九號" one 號 serves both.
        let pattern =
            /(?:(前年|去年|今年|明年|後年|[0-9]{4}年)的?)?(?:(上+|下+|這)個?月的?|([0-9]{1,2}|[一二三四五六七八九十]{1,2})月)?([0-9]{1,2}|[一二三四五六七八九十廿]{1,3})(?:[號号日](?!出口|線|月台|門|店|館|樓|桌|房|公園|遊|券|票)|(?=\s*(?:[到至~～–—、或-]|還是)\s*(?:[0-9]{1,2}|[一二三四五六七八九十廿]{1,3})[號号日]))/
        let found = text.matches(of: pattern).compactMap { match -> SpokenDate? in
            date(
                year: match.output.1, months: match.output.2, month: match.output.3,
                number: match.output.4, range: match.range, in: text, today: today)
        }
        // "九月二十五" and "9/25". A small number needs an end after it: "九月一起去" is no first.
        let short =
            /(?:(下+|這)個?月|([0-9]{1,2}|[一二三四五六七八九十]{1,2})月|([0-9]{1,2})\/)([0-9]{1,2}|[一二三四五六七八九十廿]{2,3}|[一二三四五六七八九十](?=[，,。？?！!\s]|禮拜|星期|週|周|$))(?![0-9一二三四五六七八九十廿號号日個点點天年人次歲塊元分幾多月\/])/
        let withoutUnit = text.matches(of: short).compactMap { match -> SpokenDate? in
            guard !found.contains(where: { $0.range.overlaps(match.range) }) else { return nil }
            return date(
                year: nil, months: match.output.1, month: match.output.2 ?? match.output.3,
                number: match.output.4, range: match.range, in: text, today: today)
        }
        return found + withoutUnit
    }

    private static func date(
        year: Substring?, months: Substring?, month: Substring?, number: Substring,
        range: Range<String.Index>, in text: String, today: PlanDay
    ) -> SpokenDate? {
        let before = text[..<range.lowerBound]
        // "中山路八號" is an address.
        guard let number = SpokenNumber.value(number),
            before.firstMatch(of: /[路街巷弄段][0-9一二三四五六七八九十百]*$/) == nil
        else { return nil }
        // "203號" is a misheard day at best, and a lunar date is another day.
        if before.contains(/(?:[0-9一二三四五六七八九十百廿]|農曆的?|舊曆的?|陰曆的?)$/) {
            return SpokenDate(day: nil, range: range, isUnread: true)
        }
        guard (1...31).contains(number) else { return nil }
        let day: PlanDay?
        var kind = Kind.date
        if let months {
            let offset =
                months == "這" ? 0 : months.hasPrefix("上") ? -months.count : months.count
            day = today.inMonth(offset: offset, day: number)
        } else if let month {
            let month = SpokenNumber.value(month) ?? 0
            if let year {
                day = PlanDay(year: Self.year(year, today: today), month: month, day: number)
            } else {
                day = nearest(
                    [-1, 0, 1].map { PlanDay(year: today.year + $0, month: month, day: number) },
                    today: today)
            }
        } else {
            kind = .number(number)
            // On the 28th, "十五號" is the one next month. On the 17th, it may well be the one two
            // days ago.
            let current = today.inMonth(offset: 0, day: number)
            let isJustPast = current.map { (1...7).contains($0.days(until: today)) } ?? false
            day =
                current.flatMap { $0 < today ? nil : $0 }
                ?? (isJustPast ? nil : today.inMonth(offset: 1, day: number))
        }
        return SpokenDate(day: day.flatMap { $0 < today ? nil : $0 }, range: range, kind: kind)
    }

    /// Picks the coming day, unless the words may well mean one just past. On 24 December,
    /// "十二月二十號" was four days ago, not a plan for next year.
    ///
    /// - Parameter days: The day in the last, this and the next year.
    private static func nearest(_ days: [PlanDay?], today: PlanDay) -> PlanDay? {
        if let current = days[1], current >= today {
            // Early in January, "十二月二十號" may be the one some days ago.
            return days[0].map { $0.days(until: today) <= 60 } ?? false ? nil : current
        }
        guard let next = days[2], let previous = days[1] ?? days[0] else { return days[2] }
        return previous.days(until: today) < today.days(until: next) ? nil : next
    }

    private static func year(_ text: Substring, today: PlanDay) -> Int {
        switch text {
        case "前年": today.year - 2
        case "去年": today.year - 1
        case "今年": today.year
        case "明年": today.year + 1
        case "後年": today.year + 2
        default: Int(text.dropLast()) ?? 0
        }
    }

    /// Days after Monday.
    private static func weekday(_ text: Substring) -> Int? {
        text == "日" || text == "天" ? 6 : SpokenNumber.value(text).map { $0 - 1 }
    }
}

enum SpokenNumber {
    /// Reads "7", "七", "十二" or "二十三". Everything spoken in dates and times is below 100.
    static func value(_ text: Substring) -> Int? {
        if let number = Int(text) { return number }
        let text = text.replacing("廿", with: "二十")[...]
        let digits: [Character: Int] = [
            "零": 0, "一": 1, "二": 2, "兩": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8,
            "九": 9,
        ]
        let parts = text.split(separator: "十", omittingEmptySubsequences: false)
        func digit(_ part: Substring, whenEmpty: Int) -> Int? {
            part.isEmpty ? whenEmpty : part.count == 1 ? digits[part.first!] : nil
        }
        switch parts.count {
        case 1: return digit(parts[0].drop { $0 == "零" && parts[0].count > 1 }, whenEmpty: 0)
        case 2:
            guard let tens = digit(parts[0], whenEmpty: 1), let ones = digit(parts[1], whenEmpty: 0)
            else { return nil }
            return tens * 10 + ones
        default: return nil
        }
    }
}
