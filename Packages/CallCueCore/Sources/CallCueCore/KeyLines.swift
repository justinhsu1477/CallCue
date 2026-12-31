/// The lines of a finished call that matter, found one window of lines at a time. A model picks line
/// numbers, and the rules here add the lines that belong to them.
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

    /// The call. Every position counts its lines.
    public let transcript: Transcript
    /// Positions of the lines to show so far, in call order.
    public private(set) var shown: [Int] = []
    /// Whether any line is shown because of a pick. Otherwise the model could not read what is shown.
    public private(set) var hasPicks = false
    private let windows: [Window]
    /// The picks of each window asked so far. Nil when the model could not read it.
    private var answers: [Set<Int>?] = []

    /// - Parameter transcript: The call `withWholeSentences`, or half a sentence could be left out.
    public init(_ transcript: Transcript) {
        let count = transcript.lines.count
        let size = Self.windowSize
        let starts = stride(from: 0, to: count - size, by: size)
        // The last window always has the last lines, so it can repeat some of the one before.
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
    ///   window. Then all its lines that say something are shown, because nobody knows what they hold.
    public mutating func add(_ picks: [Int]?) {
        guard let window = nextWindow else { return }
        answers.append(picks.map { Set($0.filter(window.lines.contains)) })

        let lines = transcript.lines
        let picked = Set(answers.compactMap(\.self).joined())
        let replies = picked.map { $0 + 1 }.filter {
            $0 < lines.count && lines[$0].isReply(to: lines[$0 - 1])
        }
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
        var found = picked.union(replies).union(unread.subtracting(readable))
            .filter { !lines[$0].saysNothing }
        for position in 1..<lines.count where found.contains(position - 1) {
            let (last, line) = (lines[position - 1], lines[position])
            // Who answers "嗯" can go on with "沒辦法耶". Without that, a refusal would look like a yes.
            let goesOn = last.saysNothing && line.speaker == last.speaker
            if goesOn || line.isBareAnswer(to: last) { found.insert(position) }
        }
        shown = found.filter {
            !lines[$0].saysNothing || lines[$0].isBareAnswer(to: lines[$0 - 1])
        }.sorted()
        hasPicks = !picked.union(replies).isDisjoint(with: shown)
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
    private static let particles: Set<Character> = Set("啊喔哦耶啦齁嘛欸呀唷那嗯，。 ")
    private static let emptyWords = [
        "喂", "你好", "您好", "哈囉", "嗨", "早安", "晚安", "掰掰", "拜拜", "再見", "好的", "好", "對", "是", "了解",
        "我知道了", "知道了", "哈", "呵", "嘿", "謝謝你", "謝謝您", "謝謝", "感謝", "不客氣", "真的假的", "真的", "哇", "天",
        "太好了", "辛苦了",
    ]
    private static let askWords = [
        "嗎", "呢", "好不好", "要不要", "可不可以", "是不是", "對不對", "會不會", "有沒有", "能不能", "行不行", "願不願意", "怎麼",
        "什麼", "多少", "哪", "幾",
    ]
    private static let refuseWords = ["不用", "不要", "不行", "沒辦法", "沒有辦法", "算了", "不能", "不需要"]
    private static let changeWords = [
        "改成", "改到", "改在", "改禮拜", "那改", "就改", "換成", "還是", "等一下", "不然",
    ]

    /// Whether the line is only greetings, "好", laughter or thanks.
    fileprivate var saysNothing: Bool {
        var rest = text.filter { !Self.particles.contains($0) }[...]
        while !rest.isEmpty {
            guard let word = Self.emptyWords.first(where: { rest.hasPrefix($0) }) else {
                return false
            }
            rest.removeFirst(word.count)
        }
        return true
    }

    /// Speech recognition writes question marks. The measured calls had none.
    private var isQuestion: Bool {
        (Self.askWords + ["？", "?"]).contains(where: text.contains)
    }

    /// Whether the line has to be shown with the picked line before it: the other person answers a
    /// question, or refuses or changes something. Without it, a refused offer would look agreed.
    fileprivate func isReply(to line: Self) -> Bool {
        speaker != line.speaker
            && (line.isQuestion
                || (Self.refuseWords + Self.changeWords).contains(where: text.contains))
    }

    /// Whether the line says nothing by itself but answers the other person, as "好" does after
    /// "那禮拜五好不好？". Without it nobody sees that the question was accepted.
    fileprivate func isBareAnswer(to line: Self) -> Bool {
        saysNothing && speaker != line.speaker && line.isQuestion
    }
}
