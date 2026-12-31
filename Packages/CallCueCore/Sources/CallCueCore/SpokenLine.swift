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
        let period = /[的\s]?(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))/
        guard let match = text[index...].prefixMatch(of: period) else { return nil }
        let owner = times.first { $0.range.overlaps(match.range) }
        return owner.map { $0.hour == hour } ?? true ? String(match.output.1) : nil
    }
}

extension SpokenLine {
    /// Whether the line suggests or settles something, as in "那禮拜天呢？" or "改禮拜天好了", and does
    /// not only mention a day, as in "我姐禮拜天生日".
    var isProposal: Bool {
        text.contains(/不是|改|換|延|挪|移|提早|提前|往後|呢|嗎|[？?]|好不好|可以|那|好了|吧|約|不然|還是|再/)
    }

    /// The last period that is offered without a day or an hour, as in "早上可以" or "中午一起吃飯".
    /// "早上我有課" offers nothing.
    var offeredPeriod: String? {
        text.matches(
            of:
                /(早上|上午|中午|下午|傍晚|晚上)(?=可以|好|行|都|一起|見|吧|啊|呢|嗎|[，,。？?]|$)/
        ).last { match in !times.contains { $0.range.overlaps(match.range) } }
            .map { String($0.output.1) }
    }

    /// Whether the line starts by accepting what the other person just said, without a "but".
    var isAcceptance: Bool {
        text.prefixMatch(
            of:
                /[喔哦嗯啊欸，, ]*(?:好(?![像不難多煩遠嗎可看吃玩笑])|可以(?![嗎不改])|沒問題|沒差|沒關係|行(?!不)|當然|對(?!不起|了)|都可以|我可以|就這樣|那就|了解|收到|[Oo][Kk])/
        ) != nil && !text.contains(/可是|但是|不過|不行|沒辦法|還是|不要|不能|沒空/)
    }
}

/// Words that move a plan by some time from where it was, such as "晚一個小時" or "順延一天".
struct SpokenShift {
    let days: Int
    let minutes: Int
    let start: String.Index

    static func all(in text: String) -> [SpokenShift] {
        // "會晚半小時到" is being late, not a new time.
        let pattern =
            /(提早|提前|往前(?:挪|移)?|早|順延|往後(?:延|挪|移)?|延後|延|晚)(半|[0-9]{1,2}|[一二兩三四五六七八九十]{1,3})?(個?(?:小時|鐘頭)半?|個半(?:小時|鐘頭)|分鐘|天|個?(?:禮拜|星期|週|周))(?![一二三四五六日]|[內之以]|才?到|才|下班|起床|睡|出門)/
        return text.matches(of: pattern).compactMap { match in
            let (_, direction, amount, unit) = match.output
            // "晚個小時" is one hour. "早天" is nothing.
            guard amount != nil || unit.hasPrefix("個") else { return nil }
            // "晚個半小時" is half an hour, "晚一個半小時" an hour and a half.
            let isHalf = amount == "半" || amount == nil && unit.hasPrefix("個半")
            guard let count = isHalf ? 0 : amount.map(SpokenNumber.value) ?? 1 else { return nil }
            let sign = "提早往前".contains(direction.first!) && !direction.hasPrefix("往後") ? -1 : 1
            var days = 0
            var minutes = 0
            if unit.contains("時") || unit.contains("頭") {
                minutes = count * 60 + (isHalf || unit.contains("半") ? 30 : 0)
            } else if unit == "分鐘" {
                minutes = count
            } else {
                days = count * (unit == "天" ? 1 : 7)
            }
            guard days + minutes > 0 else { return nil }
            return SpokenShift(
                days: sign * days, minutes: sign * minutes, start: match.range.lowerBound)
        }
    }
}
