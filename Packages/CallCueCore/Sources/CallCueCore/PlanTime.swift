import Foundation

/// A time on a 24-hour clock, counted from the start of the plan's day. Hour 24 is the midnight that
/// ends the day.
public struct ClockTime: Codable, Hashable, Comparable, Sendable {
    public let hour: Int
    public let minute: Int

    public var label: String {
        let period =
            switch hour {
            case 0..<5: "凌晨"
            case 5..<12: "早上"
            case 12: "中午"
            case 13..<18: "下午"
            case 18..<24: "晚上"
            case 24: "半夜"
            default: "隔天凌晨"
            }
        let clock = hour % 12 == 0 && hour > 0 ? 12 : hour % 12
        return "\(period) \(clock):\(minute < 10 ? "0" : "")\(minute)"
    }

    /// Nil when it would fall on another day than the plan's.
    func adding(minutes: Int) -> ClockTime? {
        let total = hour * 60 + minute + minutes
        return total >= 0 ? ClockTime(hour: total / 60, minute: total % 60) : nil
    }

    public static func < (a: ClockTime, b: ClockTime) -> Bool {
        (a.hour, a.minute) < (b.hour, b.minute)
    }
}

/// A start time as it was spoken. "七點" alone fits both morning and evening, and a call may name
/// several times, so it keeps every reading until the user picks one.
public struct PlanTime: Codable, Hashable, Sendable {
    public let options: [ClockTime]
    /// Nil while it is unclear which reading is meant.
    public private(set) var chosen: ClockTime?

    public var isUnclear: Bool { options.count > 1 }

    /// Returns nil when no time was spoken.
    init?(_ options: [ClockTime]) {
        guard !options.isEmpty else { return nil }
        self.options = Set(options).sorted()
        chosen = self.options.count == 1 ? self.options[0] : nil
    }

    public mutating func choose(_ clock: ClockTime) {
        if options.contains(clock) { chosen = clock }
    }

    /// Whether people keep the period in mind when they name another hour. "晚上七點" and then
    /// "八點" stays in the evening, but "早上十點" and then "一點" does not stay in the morning.
    static func isUsual(hour: Int, period: String) -> Bool {
        switch period {
        case "清晨", "早上", "上午", "早": (5...11).contains(hour)
        case "中午": (11...12).contains(hour) || hour == 1
        case "下午", "傍晚": (1...9).contains(hour)
        case "晚上", "晚": (5...11).contains(hour)
        default: false
        }
    }

    /// Whether a time on the clock lies in a period such as "下午".
    static func isIn(_ period: String, _ clock: ClockTime) -> Bool {
        switch period {
        case "凌晨", "清晨": (0..<8).contains(clock.hour)
        case "早上", "上午", "早": (5..<12).contains(clock.hour)
        case "中午": (11..<14).contains(clock.hour)
        case "下午": (12..<19).contains(clock.hour)
        case "傍晚": (16..<20).contains(clock.hour)
        default: clock.hour >= 17
        }
    }

    /// The hours that a spoken hour can mean, given a period such as "晚上".
    static func hours(_ spoken: Int, period: String?) -> [Int] {
        guard (1...12).contains(spoken) else { return [spoken] }
        let morning = spoken % 12
        let afternoon = morning + 12
        return switch period {
        case "凌晨", "清晨", "早上", "上午", "早": [morning]
        case "中午":
            spoken >= 10 && spoken < 12
                ? [spoken] : spoken == 12 || spoken <= 2 ? [afternoon] : [morning, afternoon]
        case "下午", "傍晚": [afternoon]
        case "晚上", "晚", "半夜":
            // "晚上十二點" is the midnight that ends the day. "晚上兩點" could be either day's.
            spoken == 12 ? [24] : spoken >= 5 ? [afternoon] : [morning, morning + 24]
        default: spoken == 12 ? [12, 24] : [morning, afternoon]
        }
    }
}

/// A clock time spoken in a line, before deciding which part of the day it means.
struct SpokenTime {
    /// As spoken, so 7 in "晚上七點".
    let hour: Int
    let minute: Int
    /// "晚上" in "晚上七點".
    var period: String?
    /// In "七點太早，八點好不好？" the "早" is about seven. In "不要太早，八點好不好？" it is about eight.
    let isTooEarly: Bool
    /// A bare "一點" is far more often "a little", as in "便宜一點", than one o'clock.
    let isDoubtful: Bool
    /// Set for "四點以後" and "六點以前".
    let limit: Limit?
    /// "三點才下課" says when a speaker is free, not when the plan starts. "八點才到得了" suggests eight.
    let isBusy: Bool
    /// "昨天加班到九點" has passed.
    let isPast: Bool
    /// "昨天晚上十點" has as well, but the plan may take that hour over.
    let followsPastDay: Bool
    /// "它開到九點" and "他們九點打烊" name the end of something else.
    let isEnd: Bool
    let range: Range<String.Index>

    /// "六點才有空" is `free`.
    enum Limit { case after, free, before }

    /// Whether another spoken hour can lie within this limit.
    func allows(_ other: SpokenTime) -> Bool {
        // The hour alone is enough: "四點以後" and "五點" share the same half of the day.
        let (own, others) = (hour * 60 + minute, other.hour * 60 + other.minute)
        return switch limit {
        case .after, .free: others % 720 >= own % 720
        case .before: others % 720 <= own % 720 || own % 720 == 0
        case nil: true
        }
    }

    /// Every start time in a line, in the order spoken. "七點到九點" starts at seven, so its nine
    /// is left out.
    static func all(in text: String, days: [SpokenDate]) -> [SpokenTime] {
        // A single digit after "點" needs "分" or "零": "十二點一起吃飯" is not 12:01. In "三點五個人"
        // and "七點半小時就好" the number counts something else. "兩三點" is two or three o'clock.
        let pattern =
            /(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))?(?:[，,、的約\s]|大概|大約|差不多)*(?:([0-9]{1,2}|十[一二]?|[一二兩三四五六七八九])\s*([、到至~-]|或|還是)?\s*)??([0-9]{1,2}|二十[一二三四]?|十[一二三四五六七八九]?|[零一二兩三四五六七八九])(?:[點点](?![心名]|餐(?!廳))(半(?!個|小時)|一刻|三刻|[0-9]{1,2}分|[二三四五]?十[一二三四五六七八九]?分|[零一二三四五六七八九]{1,2}分|(?:[0-9]{1,2}|零[一二三四五六七八九]|[二三四五]?十[一二三四五六七八九]?)(?![0-9一二三四五六七八九十個位人名]|小時))?|:([0-9]{2}))/
        var end: String.Index?
        // Reads only the words between the days, so that "禮拜二十點" is not 20:00.
        var starts = [text.startIndex]
        var ends: [String.Index] = []
        for day in days {
            ends.append(max(day.range.lowerBound, starts.last!))
            starts.append(max(day.range.upperBound, starts.last!))
        }
        ends.append(text.endIndex)
        let matches = zip(starts, ends).flatMap { text[$0..<$1].matches(of: pattern) }
        return matches.flatMap { match -> [SpokenTime] in
            defer { end = match.range.upperBound }
            if let end, text[end..<match.range.lowerBound].wholeMatch(of: /\s*[到至~～–—-]\s*/) != nil
            {
                return []
            }
            let before = text[..<match.range.lowerBound].last
            // "第二點" counts reasons, not hours.
            guard before != "第" || match.output.1 != nil,
                let hour = SpokenNumber.value(match.output.4), (0...24).contains(hour)
            else { return [] }
            let after = text[match.range.upperBound...]
            // "收到，七點見" has no "到七點".
            let words =
                "，,、".contains(text[match.range.lowerBound])
                ? "" : text[..<match.range.lowerBound]
            // The words since a day that has passed: "昨天加班到十點" and "昨天去了，排到九點" are over. In "昨天訂了晚上
            // 八點的票" and "昨天他說上班到六點" only the booking or the talk is.
            let past = days.last { $0.range.upperBound <= words.endIndex }.flatMap { day in
                day.day == nil && !day.isUnread
                    && !text[..<day.range.upperBound].contains(/每.{0,4}$/)
                    ? words[day.range.upperBound...] : nil
            }
            let isPast =
                past?.contains(
                    /^[^，,。？?！!說講問看改換排訂定知]*[班課忙睡玩唱]到$|去[了過][，,][^說講問要]*[排等]到$/) ?? false
                && !after.hasPrefix("的")
            let isTooEarly =
                ["早", "晚"].contains(match.output.1)
                && text[..<match.range.lowerBound].contains(
                    /(?:^|[^要別能以想])(?:[太好]|.麼|比較|.[點点])$/)
            let isCount =
                match.output.6 != nil && after.prefixMatch(of: /\s*(?:個|位|人|名|小時)/) != nil
            let minute: Int? =
                switch match.output.5 ?? match.output.6 {
                case nil: 0
                // Recognition writes "七點，十個人" as "7:10個人".
                case .some where isCount: 0
                case .some("半"): 30
                case .some("一刻"): 15
                case .some("三刻"): 45
                case .some(let words):
                    SpokenNumber.value(words.last == "分" ? words.dropLast() : words)
                }
            guard let minute, (0..<60).contains(minute) else { return [] }

            // "改到一點" is a time. "改一點" can also mean changing a little.
            let followsMove =
                text[..<match.range.lowerBound].hasSuffix("改到")
                || text[..<match.range.lowerBound].hasSuffix("改成")
            let isBareOne =
                match.output.4 == "一" && match.output.5 == nil && match.output.6 == nil
            let followsDay = days.contains { $0.range.upperBound == match.range.lowerBound }
            if isBareOne, match.output.1 == nil {
                // Never a time: "早一點", "快一點", "靠近一點", "一點都不", "一點點".
                if before.map({ "早晚有快慢差了多少大小好近遠宜貴高低輕重聲靜淡辣甜鹹冷熱涼暖瘦鬆".contains($0) }) ?? false
                    || after.first.map({ "都也點点".contains($0) }) ?? false
                {
                    return []
                }
            }
            let limit: Limit? = after.prefixMatch(
                of: /\s*(?:([以之][後前]|過後)|(?:多|左右)?才(?:會|能)?有空)/
            ).map { $0.output.1.map { $0.hasSuffix("前") ? .before : .after } ?? .free }
            // "兩三點" names both hours, "兩到四點" starts at two.
            var hours = [hour]
            if let first = match.output.2.flatMap(SpokenNumber.value) {
                switch match.output.3 {
                case nil:
                    // "十一二點" is eleven or twelve.
                    if first % 10 + 1 == hour { hours = [first, first + 1] }
                case .some("、"), .some("或"), .some("還是"): hours = [first, hour]
                default: hours = [first]
                }
            }
            return hours.map {
                SpokenTime(
                    hour: $0, minute: minute, period: match.output.1.map(String.init),
                    isTooEarly: isTooEarly,
                    isDoubtful: isBareOne && hours == [hour] && match.output.1 == nil
                        && !followsDay && !followsMove,
                    limit: limit,
                    isBusy: after.prefixMatch(of: /\s*(?:多|左右)?才(?:會|能)?(?:下|回|到家|結束|忙完)/)
                        != nil,
                    isPast: isPast, followsPastDay: past?.allSatisfy { " 的".contains($0) } ?? false,
                    isEnd: isEnd(before: words, after: after),
                    range: match.range)
            }
        }
    }

    /// Whether the words around an hour, or around the "幾點" that asks for it, say that a place closes then
    /// or that nobody can come later. The hour when something else begins stays, because after
    /// "他們十點才開" people go at ten. So do "我忙到七點", "你開會開到幾點？" and "到八點才有位子".
    static func isEnd(before: Substring, after: Substring) -> Bool {
        let isOfShop = before.contains(/(?:他們|它|那[家間邊裡])[^，,。？?！!]*$/)
        return before.contains(/[能以]待到\s*$/)
            || after.prefixMatch(of: /\s*以(?:後就?不[能行]|前都在)/) != nil
            || after.prefixMatch(of: /\s*才/) == nil
                && before.contains(
                    /(?:^|[，,。？?！!\s])(?:(?![我你會課](?!家))[^，,。？?！!\s])+(?:[開館店局行池](?:好像)?|[館店局行池病們]只|只收)到\s*$/
                )
            || isOfShop
                && after.prefixMatch(of: /\s*(?:開到|就?(?:打烊|收攤|關))/) != nil
    }
}
