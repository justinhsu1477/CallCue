import Foundation

/// Keeps only a place that someone said, because the model also answers with a time or a guess.
enum SpokenPlace {
    /// - Parameter title: "瑜珈課" is no place for "瑜珈課", unless someone goes "到" it.
    static func clean(
        _ answer: String, title: String, in transcript: Transcript, today: PlanDay
    ) -> String? {
        // The model may join two places or repeat the "在" before one.
        let parts = [answer[...]] + answer.split { "，,、 ".contains($0) }
        let place = parts.map { $0.trimmingPrefix(/在|到|去/) }.first { place in
            let words = SpokenLine(String(place), speaker: .user, today: today)
            return !place.isEmpty && words.days.isEmpty && words.times.isEmpty
                && place.firstMatch(of: /一起|大家|^(?:哪裡|哪邊|那邊|這邊|旁邊|店家|平日|早上|上午|中午|下午|傍晚|晚上)$/) == nil
                && transcript.lines.contains { names($0.text, place, title: title) }
        }.map(String.init)
        // "在我家" is sometimes answered as "在家".
        guard place == "家" else { return place }
        return ["我家", "你家"].first { home in
            transcript.lines.contains { $0.text.contains(home) }
        }
    }

    /// "熱炒" in "去吃熱炒" is the food, not the place.
    private static func names(_ text: String, _ place: Substring, title: String) -> Bool {
        text.ranges(of: place).contains { range in
            let before = text[..<range.lowerBound].last ?? "。"
            let isMeetingPoint =
                "在到去".contains(before)
                || text[range.upperBound...].prefixMatch(of: /等|見|集合|碰面/) != nil
            return title.contains(place)
                ? isMeetingPoint : !"吃喝看買打玩唱".contains(before)
        }
    }
}

enum SpokenTitle {
    /// The model calls a lunch "晚餐" when nobody named the meal. Then "吃飯" is all that is known.
    static func clean(_ answer: String, in transcript: Transcript) -> String {
        answer.replacing(/吃?([早午晚]餐)/) { match in
            transcript.lines.contains { $0.text.contains(match.output.1) }
                ? String(match.output.0) : "吃飯"
        }
    }
}
