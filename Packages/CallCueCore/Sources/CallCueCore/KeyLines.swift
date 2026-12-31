/// The lines of a finished call that matter, found one window of lines at a time. A model picks line
/// numbers, and the rules here add the lines without which those would mislead.
///
/// The sizes, word lists and rules were measured together with the instructions in `LinePicker`
/// (ADR-0007). Score them again with experiments/key-lines after any change.
public struct KeyLines: Sendable {
    /// A stretch of the call that the model reads at once.
    public struct Window: Sendable {
        /// The most lines the model may pick.
        public static let limit = 4
        /// Positions in the lines of the transcript.
        public let lines: Range<Int>
    }

    private static let windowSize = 10
    /// Windows overlap by half. What the model leaves out in one, it often picks in the next.
    private static let step = 5
    /// How many turns later a plan can still be refused, changed or get its time.
    private static let reach = 3

    /// A line that says something, or a bare "好" that answers a question.
    private struct Turn {
        /// Its position in the lines of the transcript.
        let position: Int
        let line: Transcript.Line
        /// Whether the turn before it is a question of the other person.
        let isAnswer: Bool
        /// Whether it is a bare "好" or a "不用" to the turn before it, and means little without it.
        let needsLast: Bool
        // Kept, because every new pick goes through all turns again.
        let saysNothing: Bool
        let isBareYes: Bool
        let isQuestion: Bool
        let refuses: Bool
        let changes: Bool
        let namesDay: Bool
        let namesTime: Bool

        init(position: Int, line: Transcript.Line, after last: Turn?) {
            let isReply = last.map { $0.line.speaker != line.speaker } ?? false
            self.position = position
            self.line = line
            isAnswer = isReply && last?.isQuestion == true
            saysNothing = line.saysNothing
            isBareYes = isAnswer && line.saysOnlyYes
            // "嗯。不用啦。" can come as two lines.
            let canRefuse = isReply || last?.isBareYes == true
            needsLast =
                isBareYes || (isAnswer && line.refuses) || (canRefuse && line.startsRefusing)
            isQuestion = line.isQuestion
            refuses = line.refuses
            changes = line.changes
            let days = SpokenDate.all(in: line.text, today: Self.anyDay)
            namesDay = !days.isEmpty
            namesTime = SpokenTime.all(in: line.text, days: days).contains { !$0.isDoubtful }
        }

        /// Only whether a day is named counts here, not which one.
        private static let anyDay = PlanDay(year: 2027, month: 1, day: 1)!
    }

    /// The call. Every position counts its lines.
    public let transcript: Transcript
    /// Positions of the lines to show so far, in call order.
    public private(set) var shown: [Int] = []
    /// Whether any line is shown because of a pick. Otherwise the model could not read what is shown.
    public private(set) var hasPicks = false
    private let windows: [Window]
    /// The turns in the windows answered so far. The rest waits, because looking for days and times
    /// takes about 2 ms a line.
    private var turns: [Turn] = []
    /// The picks of each window asked so far. Nil when the model could not read it.
    private var answers: [Set<Int>?] = []

    /// - Parameter transcript: The call `withWholeSentences`, or half a sentence could be left out.
    public init(_ transcript: Transcript) {
        let count = transcript.lines.count
        let size = Self.windowSize
        let starts = stride(from: 0, to: count - size, by: Self.step)
        // The last window always has the last lines, so it can repeat more of the one before.
        let ranges = starts.map { $0..<($0 + size) } + [max(0, count - size)..<count]
        self.transcript = transcript
        windows = ranges.filter { !$0.isEmpty }.map(Window.init)
    }

    /// The window to ask about next, or nil after the last one.
    public var nextWindow: Window? {
        answers.count < windows.count ? windows[answers.count] : nil
    }

    /// Takes the answer for `nextWindow`. Lines already shown stay, and the new ones join them.
    ///
    /// - Parameter picks: Positions of the picked lines, or nil when the model could not read the
    ///   window. Its lines that no other window could read are then shown too, because nobody knows
    ///   what they hold.
    public mutating func add(_ picks: [Int]?) {
        guard let window = nextWindow else { return }
        let firstNew = answers.isEmpty ? 0 : windows[answers.count - 1].lines.upperBound
        for position in firstNew..<window.lines.upperBound {
            let line = transcript.lines[position]
            let turn = Turn(position: position, line: line, after: turns.last)
            if !line.interrupts, turn.isAnswer || !turn.saysNothing { turns.append(turn) }
        }
        answers.append(picks.map { Set($0.filter(window.lines.contains)) })

        let picked = Set(answers.compactMap(\.self).joined())
        var unread: Set<Int> = []
        // A window that is still to come may read the lines it shares with this one.
        var readable: Set<Int> = []
        for (index, window) in windows.enumerated() {
            if index < answers.count, answers[index] == nil {
                unread.formUnion(window.lines)
            } else {
                readable.formUnion(window.lines)
            }
        }
        shown = withContext(picked.union(unread.subtracting(readable)))
        hasPicks = !picked.isDisjoint(with: shown)
    }

    /// The found lines with those that belong to them, so that a refused plan does not look agreed
    /// and a plan does not lose its day. What was shown for fewer found lines is always shown again,
    /// so the list never loses a line while it grows.
    private func withContext(_ found: Set<Int>) -> [Int] {
        var shown: Set<Int> = []
        for (index, turn) in turns.enumerated() {
            guard found.contains(turn.position) || belongs(index, to: shown) else { continue }
            shown.formUnion(start(of: index)...index)
        }
        return shown.sorted().map { turns[$0].position }
    }

    /// Whether a turn has to be shown with the turns shown before it.
    private func belongs(_ index: Int, to shown: Set<Int>) -> Bool {
        let turn = turns[index]
        if shown.contains(index - 1) {
            let last = turns[index - 1]
            // After a bare "好", either of them can still say "啊，我那天要加班" or "還是八點？". Any
            // other question to the one who said it is about something new.
            let isNew =
                turn.isQuestion && turn.line.speaker != last.line.speaker
                && !turn.namesDay && !turn.namesTime
            if turn.isAnswer || (last.isBareYes && !isNew) { return true }
        }
        return (turn.refuses || turn.changes)
            && (index - Self.reach..<index).contains(where: shown.contains)
    }

    /// The first turn that has to be shown with this one. Without what it is about, "不用" would look
    /// like the end of the plan above it, and "七點" is no plan without its day.
    private func start(of index: Int) -> Int {
        if turns[index].needsLast { return start(of: index - 1) }
        guard let day = day(of: index), day < index else { return index }
        return start(of: day)
    }

    /// The turn that names the day of this one, if it can be told.
    private func day(of index: Int) -> Int? {
        // "七點可以嗎？" answers "要約幾點？", which answers "禮拜五吃飯好不好？".
        var day = index
        while !turns[day].namesDay, turns[day].isAnswer { day -= 1 }
        if turns[day].namesDay { return day }
        // "那七點" can follow "我禮拜五有空". When several days are named, the first is shown with the
        // others.
        guard turns[index].namesTime else { return nil }
        return (max(0, index - Self.reach)..<index).first { turns[$0].namesDay }
    }

    /// The lines to show so far. Neighbours share a group, and between two groups something was left
    /// out.
    public var groups: [[Transcript.Line]] {
        var groups: [[Transcript.Line]] = []
        var last: Int?
        for position in shown {
            if last != position - 1 { groups.append([]) }
            groups[groups.count - 1].append(transcript.lines[position])
            last = position
        }
        return groups
    }
}

extension Transcript.Line {
    private static let particles: Set<Character> = Set("啊喔哦耶啦齁嘛欸呀唷那嗯")
    private static let questionMarks: Set<Character> = ["？", "?"]
    private static let emptyWords = [
        "喂", "你好", "您好", "哈囉", "嗨", "早安", "晚安", "掰掰", "拜拜", "再見", "好的", "好", "對", "是", "了解",
        "我知道了", "知道了", "哈", "呵", "嘿", "謝謝你", "謝謝您", "謝謝", "感謝", "不客氣", "真的假的", "真的", "哇", "天",
        "太好了", "辛苦了",
    ]
    private static let politeWords = ["沒關係", "沒事"]
    private static let yesWords = ["可以", "沒問題", "OK", "行", "好吧"]
    private static let askWords = [
        "嗎", "呢", "好不好", "要不要", "可不可以", "是不是", "對不對", "會不會", "有沒有", "能不能", "行不行", "願不願意", "怎麼",
        "什麼", "多少", "哪", "幾",
    ]
    /// They also find "要不要" and "能不能", which often ask for a change.
    private static let refuseWords = [
        "不用", "不要", "不行", "沒辦法", "沒有辦法", "算了", "不能", "不需要", "取消", "沒空", "來不及",
    ]
    private static let changeWords = ["改", "換成", "還是", "等一下", "不然", "延", "提前"]

    /// Whether the line is only greetings, "好", laughter or thanks. "好？" asks something.
    fileprivate var saysNothing: Bool { Self.consists(text[...], of: Self.emptyWords) }

    fileprivate var saysOnlyYes: Bool {
        Self.consists(text[...], of: Self.emptyWords + Self.yesWords)
    }

    /// Speech recognition writes question marks. Most of the measured calls had none.
    fileprivate var isQuestion: Bool {
        text.contains(where: Self.questionMarks.contains) || contains(Self.askWords)
    }

    fileprivate var refuses: Bool { contains(Self.refuseWords) }
    /// Whether nothing but "謝謝" or "沒關係" comes before the refusal.
    fileprivate var startsRefusing: Bool {
        Self.refuseWords.contains { word in
            text.firstRange(of: word).map {
                Self.consists(text[..<$0.lowerBound], of: Self.emptyWords + Self.politeWords)
            } ?? false
        }
    }
    fileprivate var changes: Bool { contains(Self.changeWords) }

    private func contains(_ words: [String]) -> Bool { words.contains(where: text.contains) }

    private static func consists(_ text: Substring, of words: [String]) -> Bool {
        var rest = text.filter {
            !particles.contains($0) && !$0.isWhitespace
                && (!$0.isPunctuation || questionMarks.contains($0))
        }[...]
        while !rest.isEmpty {
            guard let word = words.first(where: { rest.hasPrefix($0) }) else { return false }
            rest.removeFirst(word.count)
        }
        return true
    }
}
