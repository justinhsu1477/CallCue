import Foundation

/// A day named in Taiwanese Mandarin, such as "下禮拜三" or "一月三號".
struct SpokenDate {
    /// Nil when the words name a day that has passed, does not exist or cannot be worked out.
    /// Showing no day is better than showing a wrong one.
    let day: PlanDay?
    /// The words that name the day. In "今晚" only "今", because "晚" belongs to the time.
    let range: Range<String.Index>
    /// The words fit two days, as "週末" does. They only count when neither is named by itself.
    var isOpen = false
    var kind = Kind.other

    enum Kind: Equatable {
        /// "三月六號" or "下個月六號".
        case date
        /// "六號". The month follows from the words around it.
        case number(Int)
        /// "禮拜六" without "下" or "這", as days after Monday.
        case weekday(Int)
        case other

        var isDate: Bool {
            switch self {
            case .date, .number: true
            default: false
            }
        }
    }

    /// Every day named in a line, in the order spoken.
    ///
    /// - Parameter earlier: The days named in each line before, which tell what "六號" means.
    static func all(
        in text: String, today: PlanDay, after earlier: [[SpokenDate]] = []
    ) -> [SpokenDate] {
        let weekends = weekends(in: text, today: today)
        let found =
            weekends
            + (relativeDays(in: text, today: today) + weekdays(in: text, today: today)
            + monthDays(in: text, today: today)).filter { day in
                !weekends.contains { $0.range.overlaps(day.range) }
            }
        let sorted = found.sorted { $0.range.lowerBound < $1.range.lowerBound }
        return withoutEnds(
            settled(sorted, in: text, today: today, after: earlier), in: text)
    }

    /// Gives "六號" its month and joins a weekday with the date beside it: in "二十號喔，禮拜六" both
    /// are one day, and the weekday tells the month.
    private static func settled(
        _ found: [SpokenDate], in text: String, today: PlanDay, after earlier: [[SpokenDate]]
    ) -> [SpokenDate] {
        var result: [SpokenDate] = []
        var skipsNext = false
        for (index, spoken) in found.enumerated() {
            if skipsNext {
                skipsNext = false
                continue
            }
            let before = earlier.flatMap(\.self) + result
            let next = found.dropFirst(index + 1).first
            let isBeside =
                next.map {
                    spoken.range.upperBound <= $0.range.lowerBound
                        && text[spoken.range.upperBound..<$0.range.lowerBound]
                            .wholeMatch(of: /[，, 的是喔哦啊欸就那天剛好]*/) != nil
                } ?? false
            // "二十號，禮拜六" or "禮拜六，二十號".
            if isBeside, let next, let weekday = spoken.weekday ?? next.weekday {
                let date = spoken.weekday == nil ? spoken : next
                let candidates = date.meanings(after: before, today: today)
                if let day = candidates.first(where: { $0.weekday == weekday }) {
                    let range = spoken.range.lowerBound..<next.range.upperBound
                    result.append(SpokenDate(day: day, range: range, kind: .date))
                    skipsNext = true
                    continue
                }
            }
            switch spoken.kind {
            case .number(let number):
                let isRecent = (earlier.suffix(2).flatMap(\.self) + result).contains {
                    $0.kind == .date
                }
                let same = before.last { $0.kind == .date && $0.day?.day == number }?.day
                let inMonth = before.last { $0.kind == .date }?.day?.inMonth(offset: 0, day: number)
                    .flatMap { $0 < today ? nil : $0 }
                if let day = same ?? (isRecent ? inMonth : nil) {
                    result.append(SpokenDate(day: day, range: spoken.range, kind: .date))
                } else if let inMonth, let day = spoken.day, inMonth != day {
                    result += [day, inMonth].map {
                        SpokenDate(day: $0, range: spoken.range, isOpen: true)
                    }
                } else {
                    result.append(spoken)
                }
            case .weekday(let weekday):
                // "二十號" answered by "禮拜六喔？" or "那天是禮拜六". "那禮拜六呢？" is another day.
                let isAbout =
                    text[..<spoken.range.lowerBound].contains(/(?:那天|號)[^，,。？?]{0,3}是$/)
                    || text[..<spoken.range.lowerBound].allSatisfy { "喔哦嗯啊欸，, ".contains($0) }
                        && text[spoken.range.upperBound...].prefixMatch(of: /[喔哦嗎耶欸對]/) != nil
                let date = earlier.last?.last { $0.kind.isDate }?.day
                let isSame = isAbout && date?.weekday == weekday
                result.append(
                    isSame ? SpokenDate(day: date, range: spoken.range, kind: .date) : spoken)
            default: result.append(spoken)
            }
        }
        return result
    }

    private var weekday: Int? { if case .weekday(let day) = kind { day } else { nil } }

    /// Every day a date can mean, likeliest first. Empty for words that are no date.
    private func meanings(after before: [SpokenDate], today: PlanDay) -> [PlanDay] {
        switch kind {
        case .date: return [day].compactMap(\.self)
        case .number(let number):
            let named = before.last { $0.kind == .date }?.day?.inMonth(offset: 0, day: number)
            return [named, day, today.inMonth(offset: 1, day: number)]
                .compactMap(\.self).filter { $0 >= today }
        default: return []
        }
    }

    /// "禮拜三到禮拜五" is one trip that starts on Wednesday, but "禮拜三到禮拜五都可以" is a choice.
    private static func withoutEnds(_ found: [SpokenDate], in text: String) -> [SpokenDate] {
        found.enumerated().filter { index, spoken in
            guard index > 0 else { return true }
            let start = found[index - 1].range.upperBound
            return start > spoken.range.lowerBound
                || text[start..<spoken.range.lowerBound].wholeMatch(of: /\s*[到至~～–—-]\s*/) == nil
                || text[spoken.range.upperBound...].prefixMatch(of: /.{0,4}(?:都|哪|之間|選|其中)/)
                    != nil
        }.map(\.element)
    }

    private static func relativeDays(in text: String, today: PlanDay) -> [SpokenDate] {
        text.matches(of: /大後天|後天|明天|明(?=[早晚])|今天|今(?=[早晚])/).map { match in
            let offset =
                switch match.output {
                case "大後天": 3
                case "後天": 2
                case "明天", "明": 1
                default: 0
                }
            return SpokenDate(day: today.adding(days: offset), range: match.range)
        }
    }

    /// Saturday and Sunday for "這個週末" or "禮拜六日".
    private static func weekends(in text: String, today: PlanDay) -> [SpokenDate] {
        text.matches(of: /(上|下|這|每)?個?(?:(?:禮拜|星期|週|周)六日|[週周]末)/).flatMap { match in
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
                    isOpen: true)
            }
        }
    }

    private static func weekdays(in text: String, today: PlanDay) -> [SpokenDate] {
        // "下週三點" is next week at three, and "一個禮拜五天" is a number of days. But "禮拜五天氣好"
        // and "禮拜六個人票" name a day. "這禮拜六個人" may be six people, "這禮拜六個人票" is not.
        // "下禮拜天氣不錯" is next week and its weather, "禮拜天氣溫很低" is a Sunday.
        let pattern =
            /(上+|下+|這)?個?(?:禮拜|星期|週|周)([一二三四五六日1-6]|天(?!色|氣(?!溫)))(?:(?![點点天次個:])|(?=[點点][心名餐]|天[氣色空亮黑]|個(?:人[票賽秀展]|性|別)))/
        return text.matches(of: pattern).compactMap { match in
            guard let weekday = weekday(match.output.2) else { return nil }
            // "每個禮拜三", "去年禮拜天" and "下個月第一個禮拜三" are not simply the next such day.
            let before = text[..<match.range.lowerBound]
            guard before.firstMatch(of: /(?:每|第[一二三四五1-5]|月的?|去年的?|前年的?|上次的?|以前)個?$/) == nil else {
                return SpokenDate(day: nil, range: match.range)
            }
            // Weeks start on Monday, so "下禮拜天" is the Sunday at the end of next week.
            let current = today.weekday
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
                day: offset < 0 ? nil : today.adding(days: offset), range: match.range,
                kind: match.output.1 == nil ? .weekday(weekday) : .other)
        }
    }

    private static func monthDays(in text: String, today: PlanDay) -> [SpokenDate] {
        // "三號出口" and "二號線" are places, not days.
        let pattern =
            /(?:(前年|去年|今年|明年|後年|[0-9]{4}年)的?)?(?:(上+|下+|這)個?月的?|([0-9]{1,2}|[一二三四五六七八九十]{1,2})月)?([0-9]{1,2}|[一二三四五六七八九十]{1,3})[號号日](?!出口|線|月台|門|店|館|樓|桌|房|公園)/
        return text.matches(of: pattern).compactMap { match in
            guard let number = SpokenNumber.value(match.output.4), (1...31).contains(number)
            else { return nil }
            let day: PlanDay?
            var kind = Kind.date
            if let prefix = match.output.2 {
                let months =
                    prefix == "這" ? 0 : prefix.hasPrefix("上") ? -prefix.count : prefix.count
                day = today.inMonth(offset: months, day: number)
            } else if let spokenMonth = match.output.3 {
                let month = SpokenNumber.value(spokenMonth) ?? 0
                if let year = match.output.1 {
                    day = PlanDay(
                        year: Self.year(year, today: today), month: month, day: number)
                } else {
                    day = nearest(
                        [-1, 0, 1].map {
                            PlanDay(year: today.year + $0, month: month, day: number)
                        }, today: today)
                }
            } else {
                kind = .number(number)
                // On the 28th, "十五號" is the one next month. On the 17th, it may well be the one
                // two days ago.
                let current = today.inMonth(offset: 0, day: number)
                let isJustPast = current.map { (1...7).contains($0.days(until: today)) } ?? false
                day =
                    current.flatMap { $0 < today ? nil : $0 }
                    ?? (isJustPast ? nil : today.inMonth(offset: 1, day: number))
            }
            return SpokenDate(
                day: day.flatMap { $0 < today ? nil : $0 }, range: match.range, kind: kind)
        }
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
