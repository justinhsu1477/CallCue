import Foundation

/// Finds the day spoken in Taiwanese Mandarin, such as "下禮拜三" or "一月三號".
///
/// When several days are mentioned the last one counts, because a plan that moves during the call
/// ends on the day named last. Days that have passed do not count.
public struct SpokenDate: Equatable, Sendable {
    /// Midnight at the start of the day.
    public let day: Date
    /// Where the words end, so a period such as "晚上" right after them can be read too.
    let end: String.Index

    public init?(in text: String, today: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: today)
        let found =
            Self.relativeDays(in: text, today: today, calendar: calendar)
            + Self.weekdays(in: text, today: today, calendar: calendar)
            + Self.monthDays(in: text, today: today, calendar: calendar)
        let last = found.filter { $0.day >= today }.max { $0.end < $1.end }
        guard let last else { return nil }
        self = last
    }

    private init(day: Date, end: String.Index) {
        self.day = day
        self.end = end
    }

    private static func relativeDays(
        in text: String, today: Date, calendar: Calendar
    ) -> [SpokenDate] {
        text.matches(of: /大後天|後天|明天|明早|明晚|今天|今晚/).compactMap { match in
            let offset =
                switch match.output {
                case "大後天": 3
                case "後天": 2
                case "明天", "明早", "明晚": 1
                default: 0
                }
            // "今晚" also says when, so its period is left for the time to read.
            let end =
                match.output.hasSuffix("天")
                ? match.range.upperBound : text.index(before: match.range.upperBound)
            return calendar.date(byAdding: .day, value: offset, to: today)
                .map { SpokenDate(day: $0, end: end) }
        }
    }

    private static func weekdays(
        in text: String, today: Date, calendar: Calendar
    ) -> [SpokenDate] {
        let pattern = /(上+|下+|這)?個?(?:禮拜|星期|週|周)([一二三四五六日天1-6])/
        return text.matches(of: pattern).compactMap { match in
            guard let weekday = Self.weekday(match.output.2) else { return nil }
            // Weeks start on Monday, so "下禮拜天" is the Sunday at the end of next week.
            let current = (calendar.component(.weekday, from: today) + 5) % 7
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
            return calendar.date(byAdding: .day, value: offset, to: today)
                .map { SpokenDate(day: $0, end: match.range.upperBound) }
        }
    }

    private static func monthDays(
        in text: String, today: Date, calendar: Calendar
    ) -> [SpokenDate] {
        // "三號出口" and "二號線" are places, not days.
        let pattern =
            /(?:(下個月|下月)|([0-9]{1,2}|[一二三四五六七八九十]{1,2})月)?的?([0-9]{1,2}|[一二三四五六七八九十]{1,3})[號号日](?!出口|線|月台|門|店|館|樓|桌|房|公園)/
        return text.matches(of: pattern).compactMap { match in
            guard let day = SpokenNumber.value(match.output.3), (1...31).contains(day)
            else { return nil }
            var parts = DateComponents(day: day)
            if let spokenMonth = match.output.2 {
                guard let month = SpokenNumber.value(spokenMonth), (1...12).contains(month)
                else { return nil }
                parts.month = month
            }
            let nextMonth = calendar.dateInterval(of: .month, for: today)?.end
            let start = match.output.1 == nil ? today : nextMonth ?? today
            // Looks from just before the start, so that the first day itself can match.
            return calendar.nextDate(
                after: start.addingTimeInterval(-1), matching: parts, matchingPolicy: .strict
            ).map { SpokenDate(day: $0, end: match.range.upperBound) }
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
