import CallCueCore
import Foundation

/// The calls and what has to be shown of them. Every number is the number of a line, from 1.
private struct Calls: Decodable {
    struct Call: Decodable {
        let id: String
        /// Speaker and text.
        let lines: [[String]]
        let facts: [Fact]
        let old: [Old]
        /// Lines that teach nothing, such as greetings, bare questions and small talk.
        let useless: Set<Int>
    }

    /// Something the user needs to know after the call.
    struct Fact: Decodable {
        let name: String
        /// Any of these is enough. Each needs at least one line out of every group.
        let shownBy: [[Set<Int>]]
    }

    /// A version that was changed or refused later. It misleads when it is shown alone.
    struct Old: Decodable {
        let name: String
        let lines: Set<Int>
        let correctedBy: Set<Int>
    }

    let calls: [Call]
}

private struct Score {
    var lines = 0
    var shown = 0
    var facts = 0
    var missed: [String] = []
    var misleading: [String] = []
    var useless = 0
    var windows = 0
    var unread = 0
    var secondsToFirst: Double?
    var seconds = 0.0

    static func + (one: Score, other: Score) -> Score {
        Score(
            lines: one.lines + other.lines, shown: one.shown + other.shown,
            facts: one.facts + other.facts, missed: one.missed + other.missed,
            misleading: one.misleading + other.misleading, useless: one.useless + other.useless,
            windows: one.windows + other.windows, unread: one.unread + other.unread,
            seconds: one.seconds + other.seconds)
    }

    var text: String {
        let first = secondsToFirst.map { String(format: "first after %.1f s, ", $0) } ?? ""
        return """
            shown \(shown)/\(lines), useless \(useless), found \(facts - missed.count)/\(facts), \
            misleading \(misleading.count), windows not read \(unread)/\(windows), \
            \(first)all after \(String(format: "%.1f", seconds)) s
            """
    }
}

@main
private struct Scorer {
    static func main() async throws {
        var arguments = Array(CommandLine.arguments.dropFirst())
        func take(_ flag: String) -> Bool {
            guard let index = arguments.firstIndex(of: flag) else { return false }
            arguments.remove(at: index)
            return true
        }
        let showsLines = take("--show")
        let joinsSentences = !take("--raw")
        var only: [Substring]?
        if let index = arguments.firstIndex(of: "--only"), index + 1 < arguments.count {
            only = arguments[index + 1].split(separator: ",")
            arguments.removeSubrange(index...(index + 1))
        }
        guard arguments.count == 1 else {
            print("Usage: run.sh [calls.json] [--show] [--raw] [--only <id>,<id>]")
            exit(2)
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: arguments[0]))
        var total = Score()
        for call in try JSONDecoder().decode(Calls.self, from: data).calls
        where only?.contains(call.id[...]) ?? true {
            let score = try await score(call, joinsSentences: joinsSentences, showsLines: showsLines)
            print("\(call.id): \(score.text)")
            for name in score.missed { print("    missed: \(name)") }
            for name in score.misleading { print("    misleading: \(name)") }
            total = total + score
        }
        print("all: \(total.text)")
    }

    private static func score(
        _ call: Calls.Call, joinsSentences: Bool, showsLines: Bool
    ) async throws -> Score {
        var heard = Transcript()
        for (index, line) in call.lines.enumerated() {
            heard.add(
                .init(
                    speaker: line[0] == "我" ? .user : .other, start: Double(index + 1), text: line[1]),
                isFinal: true)
        }
        var score = Score(lines: call.lines.count, facts: call.facts.count)
        var keyLines = KeyLines(joinsSentences ? heard.withWholeSentences : heard)
        let clock = ContinuousClock()
        let start = clock.now
        while let window = keyLines.nextWindow {
            let picks = try await LinePicker.pick(in: window, of: keyLines.transcript)
            keyLines.add(picks)
            score.windows += 1
            if picks == nil { score.unread += 1 }
            score.seconds = (clock.now - start) / .seconds(1)
            if score.secondsToFirst == nil, !keyLines.shown.isEmpty {
                score.secondsToFirst = score.seconds
            }
        }

        // The key counts lines as they were heard. A whole sentence stands for all lines in it: its
        // own and later ones by the same speaker, up to that speaker's next sentence.
        let lines = keyLines.transcript.lines
        let shown = Set(
            heard.lines.filter { line in
                let sentence = lines.lastIndex {
                    $0.speaker == line.speaker && $0.start <= line.start
                }
                return sentence.map(keyLines.shown.contains) ?? false
            }.map { Int($0.start) })
        score.shown = shown.count
        score.useless = shown.intersection(call.useless).count
        score.missed = call.facts.filter { fact in
            !fact.shownBy.contains { $0.allSatisfy { !$0.isDisjoint(with: shown) } }
        }.map(\.name)
        score.misleading = call.old.filter {
            !$0.lines.isDisjoint(with: shown) && $0.correctedBy.isDisjoint(with: shown)
        }.map(\.name)
        if showsLines {
            for number in shown.sorted() {
                print("    \(number) \(call.lines[number - 1].joined(separator: "："))")
            }
        }
        return score
    }
}
