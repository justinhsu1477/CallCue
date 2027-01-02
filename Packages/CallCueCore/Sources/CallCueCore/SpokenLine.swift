import Foundation

/// A line of the transcript with the days and times named in it.
struct SpokenLine {
    let speaker: Speaker
    let text: String
    let days: [SpokenDate]
    let times: [SpokenTime]

    let shifts: [SpokenShift]
    /// The last period that is offered without a day or an hour, as in "早上可以" or "中午一起吃飯".
    /// "早上我有課" offers nothing.
    let offeredPeriod: String?
    /// A part of the day without an hour that the plan may move to.
    let movedPeriod: MovedPeriod?

    struct MovedPeriod {
        let period: String
        /// "改下午好不好" says that it is a move. "那下午呢" only counts once someone accepts it.
        let isClear: Bool
    }

    /// - Parameter context: What the lines before named.
    init(_ text: String, speaker: Speaker, today: PlanDay, context: inout DayContext) {
        self.speaker = speaker
        self.text = text
        days = SpokenDate.all(in: text, today: today, context: &context)
        let times = SpokenTime.all(in: text, days: days)
        self.times = times
        shifts = SpokenShift.all(in: text)
        func withoutHour(_ periods: [(period: Substring, range: Range<String.Index>)]) -> String? {
            periods.last { period in !times.contains { $0.range.overlaps(period.range) } }
                .map { String($0.period) }
        }
        offeredPeriod = withoutHour(
            text.matches(
                of:
                    /(早上|上午|中午|下午|傍晚|晚上)(?=可以|好|行|都|一起|見|吧|啊|呢|嗎|(?:出門|出發|集合)(?!的|時|前|後)|[，,。？?]|$)/
            ).map { ($0.output.1, $0.range) })
        movedPeriod = Self.movedPeriod(in: text)
    }

    /// The period spoken right after a day, as in "禮拜五晚上", when it does not belong to another
    /// hour: "禮拜五早上九點開會，七點吃飯" says nothing about seven. Nor does "禮拜五早上" about two, which
    /// may well be in the afternoon.
    func period(after index: String.Index, for hour: Int? = nil) -> String? {
        let period = /[的\s]?(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))/
        guard let match = text[index...].prefixMatch(of: period) else { return nil }
        let spoken = String(match.output.1)
        if let owner = times.first(where: { $0.range.overlaps(match.range) }) {
            return owner.hour == hour ? spoken : nil
        }
        let isMorning = ["早上", "上午", "早"].contains(spoken)
        return isMorning && hour.map { !PlanTime.isUsual(hour: $0, period: spoken) } ?? false
            ? nil : spoken
    }
}

extension SpokenLine {
    /// The words between two punctuation marks or pauses.
    static func clauses(of text: String) -> [Substring] {
        text.split { "，,。？?！!；;… ".contains($0) }
    }

    /// The clause that a word stands in, together with a request right after it, as in
    /// "晚半小時，好不好".
    func clause(around range: Range<String.Index>) -> Substring {
        let clauses = Self.clauses(of: text)
        guard let index = clauses.firstIndex(where: { $0.endIndex >= range.upperBound }) else {
            return text[range]
        }
        let start = min(clauses[index].startIndex, range.lowerBound)
        let next = clauses[index...].dropFirst().first
        let isRequest = next?.wholeMatch(of: /(?:這樣)?(?:好不好|好嗎|可以嗎|可不可以|行嗎|方便嗎)/) != nil
        return text[start..<(isRequest ? next! : clauses[index]).endIndex]
    }

    /// "改下午好不好", or a clause that is nothing but a proposal, as "下午可以嗎" is. "待到下午" and
    /// "你下午有事嗎" move nothing.
    private static func movedPeriod(in text: String) -> MovedPeriod? {
        let move =
            /.*(?:改|換|還是|不然)(?:到|成|約)?[^到]{0,4}?(早上|上午|中午|下午|傍晚|晚上)(?:好不好|可不可以|可以|好了|行|[呢嗎吧啊喔])*/
        let proposal =
            /[喔哦嗯啊欸好那就]*(早上|上午|中午|下午|傍晚|晚上)(?:再.)?(?:好不好|可不可以|可以|好了|行|[呢嗎吧啊喔])+/
        let question = /(?:可以|可不可以|能不能)(早上|上午|中午|下午|傍晚|晚上)嗎?/
        let clauses = clauses(of: text)
        if let period = clauses.compactMap({ $0.wholeMatch(of: move)?.output.1 }).last {
            return MovedPeriod(period: String(period), isClear: true)
        }
        return clauses.compactMap {
            ($0.wholeMatch(of: proposal) ?? $0.wholeMatch(of: question))?.output.1
        }.last
            .map { MovedPeriod(period: String($0), isClear: false) }
    }

    /// Whether the line suggests or settles something, as in "那禮拜天呢？" or "改禮拜天好了", and does
    /// not only mention a day, as in "我姐禮拜天生日".
    var isProposal: Bool {
        text.contains(/不是|改|換|延|挪|移|提早|提前|往後|呢|嗎|[？?]|好不好|可以|那|好了|吧|約|不然|還是|再/)
    }

    /// Whether the line starts by accepting what the other person just said, without a "but".
    ///
    /// Only a whole answer counts. "好忙喔", "對面那家" and "可以約別天嗎" accept nothing.
    var isAcceptance: Bool {
        let answer =
            /[喔哦嗯啊欸，, ]*(?:(?:那就|就這樣)|(?:都可以|我可以|當然好|當然|可以|好|對|行|沒問題|沒差|沒關係|了解|收到|照舊|一樣|沒變|[Oo][Kk])+(?:[啊喔哦啦呀的耶欸哇吧囉]|[，,。.！!、\s]|$|(?=[那我就你幾一禮星週下這明後今早上中晚0-9二三四五六七八九十])))/
        guard let match = text.prefixMatch(of: answer),
            !text.contains(/可是|但是|不過|不行|沒辦法|還是|不要|不能|沒空/)
        else { return false }
        // "可以晚一點嗎" asks. "好啊，幾點？" accepts first.
        let isWhole = match.output.last.map { "啊喔哦啦呀的耶欸哇吧囉，,。.！!、 ".contains($0) } ?? false
        let clause = text[match.range.upperBound...].prefix { !"，,。！!".contains($0) }
        return isWhole || !clause.contains(/[嗎？?]/)
    }

    /// Whether it starts with a yes, also when a "but" follows.
    var startsWithYes: Bool { text.prefixMatch(of: /[喔哦嗯啊，, ]*好[啊喔的呀，,]/) != nil }
}

extension SpokenLine {
    /// "我沒空" or "不行". In "禮拜五不行，禮拜六呢？" only the second half asks.
    var declines: Bool {
        text.matches(of: /[^，,。？?！!；;]+[？?]?/).contains {
            SpokenReply(String($0.output)).declines
        }
    }

    /// Whether it suggests something else instead of what stands, as in "還是禮拜五？".
    var isAlternative: Bool { text.contains(/改|換|還是|不然|呢|要不(?!要)/) }

    /// Whether it goes back to what was agreed first, as in "好吧那不改了" or "那就照舊". "地點照舊"
    /// says nothing about the day.
    var returnsToEarlier: Bool {
        text.contains(/(?:不|別|不用|不要)[改換](?![到成])|照舊|照原[本來]|原[本來]的?(?:那天|時間|就好)|維持原/)
            && !text.contains(/地點|地方|其他|[嗎？?]|不行|沒辦法/)
    }

    /// Whether it may move the plan or speaks against what was agreed.
    var mayMove: Bool {
        declines || SpokenReply(text).givesReason && !startsWithYes || returnsToEarlier || callsOff
            || text.contains(/改|換|不然|還是|挪|移|提早|提前/)
    }

    /// Whether it may correct a day or time, as in "不對，是禮拜五". "不對啊，那間晚上十點就關門" looks the
    /// same, so this only tells that two reports are one plan. Within one plan it takes no day away,
    /// but joining two reports can drop one.
    var isCorrection: Bool {
        !(days.isEmpty && times.isEmpty) && text.contains(/(?:^|[^對])不對/)
    }

    /// Whether it drops the whole plan.
    var callsOff: Bool {
        text.contains(/取消|算了|不去|不約|下次|改天|再約|再說|延期|延後|(?:不用|不要)了/)
    }

    /// Whether it puts the plan off without a new day, as in "看來要延期了" or "先延後好不好".
    var isPutOff: Bool {
        text.contains(/(?:延期|延後|往後延)(?!到|至|[0-9一二兩三四五六七八九十半個])/)
            && !text.contains(/(?:不|沒|別|不用|不要|不會)延/)
    }
}

/// What the words after a day or time say about it.
struct SpokenReply {
    private let text: String

    init(_ text: String) {
        // "可不可以" asks and refuses nothing.
        self.text = text.replacing(/([可能行方])不([可能行方])[以便]?/, with: "")
    }

    private var isQuestion: Bool { text.contains(/[嗎？?]|要不要|好不好|一起/) }

    var declines: Bool {
        text.contains(
            /不[太大]?(?:行|方便|[Oo][Kk])|不可以|不能(?!太)|不要(?=[啦了喔啊吧，,。！!\s]|$)|沒辦法|沒有辦法|沒有?空|沒有?時間|沒有很方便|哪有空|不在|來不及|走不開/
        ) && !isQuestion
    }

    /// "來不及" and "沒辦法那麼早" speak against an hour, not against a day.
    var declinesHour: Bool { declines && text.contains(/來不及|[那這]麼[早晚]|太[早晚]/) }

    /// "禮拜五可以" or "禮拜五我有空".
    var agrees: Bool {
        text.contains(/(?:^|[^沒不哪])(?:有空|方便|可以|[Oo][Kk])|放假|休假|沒事|沒有事|沒班|沒問題|好啊|好喔/)
            && !declines && !isQuestion
    }

    /// Whether it only tells what happens then, as in "我後天要考試" and "今天好冷喔". "我要去陽明山，歡迎你來"
    /// invites.
    var isRemark: Bool {
        text.contains(
            /^[^，,。沒不]{0,5}?(?:要(?!不)|有(?!時間|開)|會(?:下雨|很)|[好很真][忙累冷熱煩])/)
            && !text.contains(/[嗎呢吧你]|一起|[^喔哦啊][？?]/) && !agrees
    }

    /// "我要加班" and "我爸媽要來". Only a refusal when it answers a suggestion.
    var givesReason: Bool {
        text.contains(/我(?!們|看|想).*?(?:要|有|得)|有事|有約|約人|約了人/) && !agrees && !isQuestion
            && !text.contains(/也要|[好行]|沒關係|了解/)
    }
}

/// Words that move a plan by some time from where it was, such as "晚一個小時" or "順延一天".
struct SpokenShift {
    let days: Int
    let minutes: Int
    let range: Range<String.Index>
    /// "隔天" and "前一天" name another day beside the last one. "晚一天" moves it.
    var isNeighbour = false

    /// Whether the words move the plan, as "晚半小時好嗎" and "你晚一個小時再來" do. "我可能會晚十分鐘" may
    /// only be about someone who comes late.
    func isMove(in line: SpokenLine) -> Bool {
        let clause = line.clause(around: range)
        if clause.contains(/會|可能|大概|應該/) { return false }
        return clause.contains(/好不好|好嗎|可以|可不可以|[行嗎吧呢]|好了|我們|改|想|就|^你/)
            || !line.text[range].contains(/^[早晚慢]/) && !clause.contains(/[我他她](?!們)/)
    }

    /// Whether "隔天" is a day of the plan: its clause proposes the day or says what the plan does
    /// then. "隔天還要上班" and "隔天要早起" do neither.
    func isDay(ofPlanWith titleWords: [String], in line: SpokenLine) -> Bool {
        let clause = line.clause(around: range)
        let after = line.text[range.upperBound..<max(range.upperBound, clause.endIndex)]
        let isProposal =
            after.wholeMatch(
                of:
                    /(?:早上|上午|中午|下午|傍晚|晚上)?(?:好不好|可不可以|可以|好了|好嗎|行|怎麼樣|[呢嗎吧啊喔，, ])+/
            ) != nil || line.text[..<range.lowerBound].contains(/(?:改|換|延|挪|移|還是)[到成]?$/)
        let hasTime = line.times.contains {
            $0.range.lowerBound >= range.upperBound && $0.range.upperBound <= clause.endIndex
        }
        return isProposal || titleWords.contains(where: clause.contains)
            || hasTime && !after.contains(/要|得|有/)
    }

    static func all(in text: String) -> [SpokenShift] {
        // "會晚半小時到" is being late, not a new time.
        let pattern =
            /(提早|提前|往前(?:挪|移|推)?|早|順延|往後(?:延|挪|移|推)?|推遲|延後|延|晚|慢)(半|[0-9]{1,2}|[一二兩三四五六七八九十]{1,3})?(個?(?:小時|鐘頭)半?|個半(?:小時|鐘頭)|分鐘|天|個?(?:禮拜|星期|週|周))(?![一二三四五六日末]|[內之以]|才?到|才|下班|起床|睡|出門)/
        let neighbours = text.matches(of: /隔天|隔日|第二天|前一天/).map {
            SpokenShift(
                days: $0.output == "前一天" ? -1 : 1, minutes: 0, range: $0.range, isNeighbour: true)
        }
        let moves = text.matches(of: pattern).compactMap { match -> SpokenShift? in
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
                days: sign * days, minutes: sign * minutes, range: match.range)
        }
        return neighbours + moves
    }
}
