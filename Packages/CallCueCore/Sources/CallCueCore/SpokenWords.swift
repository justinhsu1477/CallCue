import Foundation

/// Keeps only a place that someone said, because the model also answers with a time or a guess.
enum SpokenPlace {
    /// - Parameter title: "瑜珈課" is no place for "瑜珈課", unless someone goes "到" it.
    static func clean(
        _ answer: String, title: String, in transcript: Transcript, today: PlanDay
    ) -> String? {
        // The model may join two places or repeat the "在" before one.
        let parts = [answer[...]] + answer.split { "，,、 ".contains($0) }
        let place = (parts + spokenParts(of: answer, in: transcript)).map {
            $0.trimmingPrefix(/在|到|去/)
        }.first { place in
            let days = SpokenDate.all(in: String(place), today: today)
            return !place.isEmpty && days.isEmpty
                && SpokenTime.all(in: String(place), days: days).isEmpty
                && place.firstMatch(
                    of: /一起|大家|照舊|一樣|沒變|^點(?!心)|^(?:哪裡|哪邊|那邊|這邊|旁邊|店家|平日|早上|上午|中午|下午|傍晚|晚上|出發)$/)
                    == nil
                && transcript.lines.contains { names($0.text, place, title: title) }
        }.map(String.init)
        // "在我家" is sometimes answered as "在家".
        guard place == "家" else { return place }
        return ["我家", "你家"].first { home in
            transcript.lines.contains { $0.text.contains(home) }
        }
    }

    /// What was really said of a place that the model put together or changed a little, longest first:
    /// "我辦公室" for "我的辦公室", "一樓門口" for "百貨公司一樓門口".
    private static func spokenParts(of answer: String, in transcript: Transcript) -> [Substring] {
        func isSaid(_ words: some StringProtocol) -> Bool {
            words.count > 1 && transcript.lines.contains { $0.text.contains(words) }
        }
        guard !isSaid(answer) else { return [] }
        let short = answer.replacing("的", with: "")
        let cuts = short.indices.dropFirst()
        // The end of a Chinese name says what it is. A beginning only counts when both were said.
        let ends = [short[...]] + cuts.map { short[$0...] }
        let beginnings = cuts.filter { isSaid(short[$0...]) }.map { short[..<$0] }
        return (ends + beginnings).filter(isSaid).sorted { $0.count > $1.count }
    }

    /// "熱炒" in "去吃熱炒" is the food, not the place.
    private static func names(_ text: String, _ place: Substring, title: String) -> Bool {
        text.ranges(of: place).contains { range in
            let before = text[..<range.lowerBound].last ?? "。"
            let isMeetingPoint =
                "在到去來".contains(before)
                || text[range.upperBound...].prefixMatch(of: /等|見|集合|碰面/) != nil
            return title.contains(place)
                ? isMeetingPoint : !"吃喝看買打玩唱".contains(before)
        }
    }
}

enum SpokenTitle {
    /// The model calls a lunch "晚餐" when nobody named the meal. Then "吃飯" is all that is known.
    /// A day in front, as in "禮拜六晚上吃飯", may not be the one agreed last.
    static func clean(_ answer: String, in transcript: Transcript, today: PlanDay) -> String {
        var title = answer
        if let day = SpokenDate.all(in: answer, today: today).first?.range,
            day.lowerBound == answer.startIndex
        {
            let rest = answer[day.upperBound...]
                .trimmingPrefix(/[的\s]*(?:早上|上午|中午|下午|傍晚|晚上|晚)?[的\s]*/)
            if rest.count > 1 { title = String(rest) }
        }
        return title.replacing(/吃?([早午晚]餐)/) { match in
            transcript.lines.contains { $0.text.contains(match.output.1) }
                ? String(match.output.0) : "吃飯"
        }
    }
}
