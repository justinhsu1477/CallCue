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
}

extension PlanTime {
    /// Finds the start time in a line. When several are mentioned, the last one counts, except that
    /// "七點到九點" starts at seven.
    ///
    /// - Parameter dayPeriod: A period such as "晚上" spoken together with the day. It applies when
    ///   the time itself has none.
    init?(in text: String, dayPeriod: String?) {
        // Without its weekday, "禮拜二十點" cannot be read as 20:00.
        let text = text.replacing(/(禮拜|星期|週|周)[一二三四五六日天]/, with: "，")
        let pattern =
            /(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|早|晚)?(?:[，,、的約]|大概|大約|差不多)*([0-9]{1,2}|二十[一二三四]?|十[一二三四五六七八九]?|[零一二兩三四五六七八九])(?:[點点](半|一刻|三刻|(?:[0-9]{1,2}|[零一二三四五十]{1,3})分?)?|:([0-9]{2}))/
        let matches = text.matches(of: pattern).filter { match in
            // "早一點", "晚一點", "有一點" and "一點都不" are not times.
            guard match.output.2 == "一", match.output.4 == nil else { return true }
            let before = text[..<match.range.lowerBound].last
            let after = text[match.range.upperBound...].first
            return match.output.1 != "早" && match.output.1 != "晚"
                && !(before.map { "有快慢差了多少大小好".contains($0) } ?? false)
                && !(after.map { "都也點".contains($0) } ?? false)
        }
        guard var chosen = matches.last else { return nil }
        if matches.count > 1 {
            let previous = matches[matches.count - 2]
            let between = text[previous.range.upperBound..<chosen.range.lowerBound]
            if between == "到" || between == "至" { chosen = previous }
        }

        guard let spoken = SpokenNumber.value(chosen.output.2), (0...24).contains(spoken)
        else { return nil }
        let minute: Int? =
            switch chosen.output.3 ?? chosen.output.4 {
            case nil: 0
            case .some("半"): 30
            case .some("一刻"): 15
            case .some("三刻"): 45
            case .some(let words): SpokenNumber.value(words.last == "分" ? words.dropLast() : words)
            }
        guard let minute, (0..<60).contains(minute) else { return nil }
        self.init(
            hours: Self.hours(spoken, period: chosen.output.1.map(String.init) ?? dayPeriod),
            minute: minute)
    }

    /// A period spoken right after the day, as in "禮拜五晚上".
    static func period(at start: String.Index, in text: String) -> String? {
        text[start...].prefixMatch(of: /的?(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))/)
            .map { String($0.output.1) }
    }

    private static func hours(_ spoken: Int, period: String?) -> [Int] {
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
