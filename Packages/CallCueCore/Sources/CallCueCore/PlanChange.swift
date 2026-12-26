import Foundation

/// A line of the transcript with the days and times named in it.
struct SpokenLine {
    let speaker: Speaker
    let text: String
    let days: [SpokenDate]
    let times: [SpokenTime]

    init(_ text: String, speaker: Speaker, today: PlanDay) {
        self.speaker = speaker
        self.text = text
        days = SpokenDate.all(in: text, today: today)
        times = SpokenTime.all(in: text, days: days)
    }

    /// The period spoken right after a day, as in "禮拜五晚上", when it does not belong to another
    /// hour: "禮拜五早上九點開會，七點吃飯" says nothing about seven.
    func period(after index: String.Index, for hour: Int? = nil) -> String? {
        let period = /的?(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))/
        guard let match = text[index...].prefixMatch(of: period) else { return nil }
        let owner = times.first { $0.range.overlaps(match.range) }
        return owner.map { $0.hour == hour } ?? true ? String(match.output.1) : nil
    }
}

/// Words that clearly move the plan, such as "改到禮拜天" or "改八點".
///
/// Being wrong here means a wrong day on the calendar without a question, so anything doubtful is
/// not a change. The user is then asked instead.
struct PlanChange {
    let line: Int
    let start: String.Index
    /// Whether the plan moves to another day. `day` stays nil when that day cannot be worked out,
    /// as in "改到下禮拜".
    let movesDay: Bool
    let day: PlanDay?
    let time: SpokenTime?
    /// "中午" in "改到禮拜天中午" or "改到中午", when no clock time follows it.
    let period: String?

    /// - Parameter reply: The line after the last one, which often holds the "好".
    static func all(in lines: [SpokenLine], reply: SpokenLine?, title: String) -> [PlanChange] {
        lines.indices.flatMap { index in
            changes(in: lines[index], at: index).filter { change, words in
                isClear(
                    words, in: lines[index], title: title,
                    later: Array(lines[(index + 1)...]) + (reply.map { [$0] } ?? []))
            }.map(\.0)
        }
    }

    private static func changes(
        in line: SpokenLine, at index: Int
    ) -> [(PlanChange, Range<String.Index>)] {
        let text = line.text
        let verb = /(?:改|換|延後?|挪|移|提[早前])(?:到|成|為|至)(?:約|在)?|改(?:約|在)?/
        return text.matches(of: verb).compactMap { match in
            func follows(_ range: Range<String.Index>, _ end: String.Index) -> Bool {
                // The time may have taken in "約" from "改約八點".
                range.lowerBound > match.range.lowerBound
                    && (range.lowerBound <= end
                        || text[end..<range.lowerBound].wholeMatch(of: /[，, 的]*/) != nil)
            }
            let day = line.days.first { follows($0.range, match.range.upperBound) }
            let end = day?.range.upperBound ?? match.range.upperBound
            let time = line.times.first { $0.range.upperBound > end && follows($0.range, end) }
            let period = time == nil ? line.period(after: end) : nil
            let vague =
                /下+個?(?:禮拜|星期|週|周|月)|月[初底]|這?個?[週周]末|過年|別天|其他天|另外一天/
            let movesDay = day != nil || text[end...].prefixMatch(of: vague) != nil
            guard movesDay || time != nil || period != nil else { return nil }
            // "改到禮拜天的那場球賽" is about something else.
            let rest = text[max(end, time?.range.upperBound ?? end)...]
            guard !rest.hasPrefix("的") || rest.hasPrefix("的話") || period != nil else { return nil }
            let change = PlanChange(
                line: index, start: match.range.lowerBound, movesDay: movesDay, day: day?.day,
                time: time, period: period)
            return (change, match.range)
        }
    }

    private static func isClear(
        _ words: Range<String.Index>, in line: SpokenLine, title: String, later: [SpokenLine]
    ) -> Bool {
        let text = line.text
        let clauseStart =
            text[..<words.lowerBound].lastIndex { "，,。！!？?；; ".contains($0) }
            .map { text.index(after: $0) } ?? text.startIndex
        let sentenceEnd =
            text[words.upperBound...].firstIndex { "。！!；;".contains($0) } ?? text.endIndex
        let sentence = text[clauseStart..<sentenceEnd]
        let question =
            /要不|能不能|可不可以|可否|是不是|好不好|行不行|[嗎呢？?]|怎麼樣|怎樣|如何|蛤|什麼|幹嘛/
        let isQuestion = sentence.contains(question)

        // Only words known to be harmless may come before "改". That rules out "不要改到", and also
        // "我的會改到明天", which moves something else.
        guard isHarmless(text[clauseStart..<words.lowerBound], in: line, title: title),
            !refuses(text[words.upperBound...])
        else { return false }

        // "我老闆的會，改到明天" names something else before the comma.
        let earlier = text[..<clauseStart].split { "，,。！!？?；; ".contains($0) }
        guard
            earlier.allSatisfy({
                !$0.contains("的") || isHarmless($0, in: line, title: title)
            })
        else { return false }

        // Only the very next answer counts. A "好" further on may be about something else.
        if let answer = later.first(where: { $0.speaker != line.speaker }) {
            let agrees = agrees(answer.text)
            if !agrees && (isQuestion || answer.text.contains(question)) { return false }
        } else if isQuestion {
            return false
        }
        return !later.contains { refuses($0.text[...]) }
    }

    private static func isHarmless(
        _ words: Substring, in line: SpokenLine, title: String
    ) -> Bool {
        var rest = ""
        var index = words.startIndex
        let known = line.days.map(\.range) + line.times.map(\.range)
        while index < words.endIndex {
            if let range = known.first(where: { $0.contains(index) }) {
                index = min(range.upperBound, words.endIndex)
            } else {
                rest.append(words[index])
                index = words.index(after: index)
            }
        }
        let harmless =
            /要不要|能不能|可不可以|是不是|要不然|要不|不然|我們|我想|我(?=不行|有事|沒空|不方便)|不行|有事|沒空|不方便|可以|可否|乾脆|還是|直接|原本|本來|之前|說好|約好|確定|決定|最後|時間|日期|這次|吃飯|聚餐|飯局|見面|[早午晚]餐|凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|[那就想先再把的約好啊欸耶喔嗯啦]/
        rest = rest.replacing(harmless, with: "")
        return rest.isEmpty || title.contains(rest)
    }

    private static func refuses(_ text: Substring) -> Bool {
        // "好不好" and "要不要" ask, and do not refuse.
        text.replacing(/好不好|行不行|要不要|能不能|可不可以/, with: "").contains(
            /不行|不要|不能|不可以|不用改|不改|不好(?!意思)|不方便|不一定|不確定|不想|沒辦法|沒空|有事|算了|取消|再說|再看|看看|想想|想一下|看一下|考慮|可能|也許|或許|應該|如果|的話|維持|照原|照舊|原本|原來|還是|但是|可是|不過|太[早晚趕]/
        )
    }

    private static func agrees(_ text: String) -> Bool {
        text.prefixMatch(
            of:
                /[喔嗯啊欸，, ]*(?:好(?![像不難多煩遠嗎可看吃玩笑])|可以(?![嗎不改])|沒問題|沒差|行(?!不)|當然|對(?!不起|了)|都可以|我可以|就這樣|那就|[Oo][Kk])/
        ) != nil && !refuses(text[...])
    }
}
