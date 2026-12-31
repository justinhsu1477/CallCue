/// The lines of a finished call that matter, found one window of lines at a time. A model picks line
/// numbers, and the rules here add the lines without which those would mislead.
///
/// The sizes, word lists and rules were measured together with the instructions in `LinePicker`
/// (ADR-0007). Score them again with experiments/key-lines after any change.
public struct KeyLines: Sendable {
    /// A stretch of the call that the model reads at once.
    public struct Window: Sendable {
        /// Positions in the lines of the transcript.
        public let lines: Range<Int>
        /// The most lines the model may pick.
        public var limit: Int { lines.count < KeyLines.windowSize ? 4 : 5 }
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
        /// Whether it says "不用" or the like to the turn before it, and means little without it.
        let refusesLast: Bool
        // Looking for words is slow, and every new pick goes through the whole call again.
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
            refusesLast = isReply && (isAnswer ? line.refuses : line.startsRefusing)
            saysNothing = line.saysNothing
            isBareYes = isAnswer && line.saysOnlyYes
            isQuestion = line.isQuestion
            refuses = line.refuses
            changes = line.changes
            namesDay = line.namesDay
            namesTime = line.namesTime
        }
    }

    /// The call. Every position counts its lines.
    public let transcript: Transcript
    /// Positions of the lines to show so far, in call order.
    public private(set) var shown: [Int] = []
    /// Whether any line is shown because of a pick. Otherwise the model could not read what is shown.
    public private(set) var hasPicks = false
    private let windows: [Window]
    private let turns: [Turn]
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
        turns = Self.turns(of: transcript)
    }

    private static func turns(of transcript: Transcript) -> [Turn] {
        var turns: [Turn] = []
        for (position, line) in transcript.lines.enumerated() where !line.interrupts {
            let turn = Turn(position: position, line: line, after: turns.last)
            if turn.isAnswer || !turn.saysNothing { turns.append(turn) }
        }
        return turns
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
            let isFound = found.contains(turn.position) && !turn.saysNothing
            guard isFound || belongs(index, to: shown) else { continue }
            // Without what it is about, "不用" would look like the end of the plan above it.
            var first = index
            while turns[first].refusesLast { first -= 1 }
            shown.formUnion((day(of: first) ?? first)...index)
        }
        return shown.sorted().map { turns[$0].position }
    }

    /// Whether a turn has to be shown with the turns shown before it.
    private func belongs(_ index: Int, to shown: Set<Int>) -> Bool {
        let turn = turns[index]
        if shown.contains(index - 1) {
            let last = turns[index - 1]
            // After a bare "好", either of them can still say "啊，我那天要加班". A question to the
            // one who said it is about something new.
            let isNew = turn.isQuestion && turn.line.speaker != last.line.speaker
            if turn.isAnswer || (last.isBareYes && !isNew) { return true }
        }
        return (turn.refuses || turn.changes)
            && (index - Self.reach..<index).contains(where: shown.contains)
    }

    /// The turn that names the day of this one, if it can be told. "七點可以嗎？" answers "要約幾點？",
    /// which answers "禮拜五吃飯好不好？". "那七點" can also follow "我禮拜五有空".
    private func day(of index: Int) -> Int? {
        var day = index
        while !turns[day].namesDay {
            let isNear = turns[index].namesTime && day > max(0, index - Self.reach)
            guard turns[day].isAnswer || isNear else { return nil }
            day -= 1
        }
        return day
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
    private static let dayWords = [
        "禮拜", "星期", "週", "今天", "今晚", "明天", "明晚", "後天", "號", "月",
    ]

    /// Whether the line is only greetings, "好", laughter or thanks. "好？" asks something.
    fileprivate var saysNothing: Bool { consists(of: Self.emptyWords) }

    fileprivate var saysOnlyYes: Bool { consists(of: Self.emptyWords + Self.yesWords) }

    /// Speech recognition writes question marks. Most of the measured calls had none.
    fileprivate var isQuestion: Bool {
        text.contains(where: Self.questionMarks.contains) || contains(Self.askWords)
    }

    fileprivate var refuses: Bool { contains(Self.refuseWords) }
    fileprivate var startsRefusing: Bool {
        let start = text.drop {
            Self.particles.contains($0) || $0.isWhitespace || $0.isPunctuation
        }
        return Self.refuseWords.contains(where: start.hasPrefix)
    }
    fileprivate var changes: Bool { contains(Self.changeWords) }
    fileprivate var namesDay: Bool { contains(Self.dayWords) }
    fileprivate var namesTime: Bool { text.contains("點") }

    private func contains(_ words: [String]) -> Bool { words.contains(where: text.contains) }

    private func consists(of words: [String]) -> Bool {
        var rest = text.filter {
            !Self.particles.contains($0) && !$0.isWhitespace
                && (!$0.isPunctuation || Self.questionMarks.contains($0))
        }[...]
        while !rest.isEmpty {
            guard let word = words.first(where: { rest.hasPrefix($0) }) else { return false }
            rest.removeFirst(word.count)
        }
        return true
    }
}
