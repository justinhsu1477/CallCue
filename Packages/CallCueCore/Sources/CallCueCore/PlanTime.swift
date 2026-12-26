import Foundation

/// A start time as it was spoken. "七點" alone fits both morning and evening, so it keeps both
/// readings until the user picks one.
public struct PlanTime: Codable, Hashable, Sendable {
    /// Possible hours on a 24-hour clock, counted from the start of the plan's day. 24 is the
    /// midnight that ends the day.
    public let hours: [Int]
    public let minute: Int
    /// Nil while it is unclear which reading is meant.
    public private(set) var hour: Int?

    public var isUnclear: Bool { hours.count > 1 }

    init(hours: [Int], minute: Int) {
        self.hours = hours
        self.minute = minute
        hour = hours.count == 1 ? hours[0] : nil
    }

    public mutating func choose(hour: Int) {
        guard hours.contains(hour) else { return }
        self.hour = hour
    }

    public static func label(hour: Int, minute: Int) -> String {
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

    /// The hours that a spoken hour can mean, given a period such as "晚上".
    static func hours(_ spoken: Int, period: String?) -> [Int] {
        guard (1...12).contains(spoken) else { return [spoken] }
        let morning = spoken % 12
        let afternoon = morning + 12
        return switch period {
        case "凌晨", "清晨", "早上", "上午", "早": [morning]
        case "中午": [spoken >= 10 && spoken < 12 ? spoken : afternoon]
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
    let period: String?
    /// A bare "一點" is far more often "a little", as in "便宜一點", than one o'clock.
    let isDoubtful: Bool
    let range: Range<String.Index>

    /// Every start time in a line, in the order spoken. "七點到九點" starts at seven, so its nine
    /// is left out.
    static func all(in text: String, days: [SpokenDate]) -> [SpokenTime] {
        let pattern =
            /(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))?(?:[，,、的約]|大概|大約|差不多)*([0-9]{1,2}|二十[一二三四]?|十[一二三四五六七八九]?|[零一二兩三四五六七八九])(?:[點点](半|一刻|三刻|(?:[0-9]{1,2}|[零一二三四五十]{1,3})分?)?|:([0-9]{2}))/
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
        return matches.compactMap { match in
            defer { end = match.range.upperBound }
            if let end, text[end..<match.range.lowerBound].wholeMatch(of: /\s*[到至~～–—-]\s*/) != nil
            {
                return nil
            }
            let before = text[..<match.range.lowerBound].last
            // "第二點" counts reasons, not hours.
            guard before != "第" || match.output.1 != nil,
                let hour = SpokenNumber.value(match.output.2), (0...24).contains(hour)
            else { return nil }
            let minute: Int? =
                switch match.output.3 ?? match.output.4 {
                case nil: 0
                case .some("半"): 30
                case .some("一刻"): 15
                case .some("三刻"): 45
                case .some(let words):
                    SpokenNumber.value(words.last == "分" ? words.dropLast() : words)
                }
            guard let minute, (0..<60).contains(minute) else { return nil }

            let isBareOne =
                match.output.2 == "一" && match.output.3 == nil && match.output.4 == nil
            let followsDay = days.contains { $0.range.upperBound == match.range.lowerBound }
            if isBareOne, match.output.1 == nil {
                let after = text[match.range.upperBound...].first
                // Never a time: "早一點", "快一點", "靠近一點", "一點都不", "一點點".
                if before.map({ "早晚有快慢差了多少大小好近遠宜貴高低輕重".contains($0) }) ?? false
                    || after.map({ "都也點点".contains($0) }) ?? false
                {
                    return nil
                }
            }
            return SpokenTime(
                hour: hour, minute: minute, period: match.output.1.map(String.init),
                isDoubtful: isBareOne && match.output.1 == nil && !followsDay,
                range: match.range)
        }
    }
}
