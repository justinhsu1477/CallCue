import CallCueCore
import Foundation

/// The file of invented calls. README.md describes the form.
struct Exam: Decodable {
    let today: String
    let calls: [Call]

    struct Call: Decodable {
        let id: String
        let today: String?
        /// Pairs of speaker, "我" or "對方", and words.
        let lines: [[String]]
        let plans: [Expected]
    }

    struct Expected: Decodable {
        let title: [String]?
        let notTitle: [String]?
        let days: [String]
        let times: [String]
        let place: [String]?
    }
}

/// Answers to both of the detector's questions for one plan, as `--save-answers` writes them.
struct Answered: Codable {
    let title: String
    let place: String
    /// Counted from 1, after `withWholeSentences`.
    let firstLine: Int
    let lastLine: Int
    /// The second question. When `ending` is missing, the on-device model answers it.
    var ending: PlanOutcome.Ending?
    var day: String?
    var time: String?

    init(_ found: FoundPlan, _ outcome: PlanOutcome) {
        title = found.title
        place = found.place
        firstLine = found.lines.lowerBound + 1
        lastLine = found.lines.upperBound + 1
        ending = outcome.ending
        switch outcome.day {
        case .day(let day): self.day = day.text
        case .unknown: day = "unknown"
        case .cannotTell: day = nil
        }
        time = outcome.time?.readings.first?.text
    }

    var found: FoundPlan? {
        guard 1 <= firstLine, firstLine <= lastLine else { return nil }
        return FoundPlan(title: title, place: place, lines: (firstLine - 1)...(lastLine - 1))
    }

    /// Nothing outside what code read in the call can be chosen.
    func outcome(of draft: PlanDraft) -> PlanOutcome? {
        guard let ending else { return nil }
        return PlanOutcome(
            ending: ending,
            day: day == "unknown"
                ? .unknown
                : draft.dayChoices.first { $0.text == day }.map { .day($0) } ?? .cannotTell,
            time: draft.timeChoices.first { $0.readings.contains { $0.text == time } })
    }
}

extension PlanDay {
    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

extension ClockTime {
    var text: String { String(format: "%02d:%02d", hour, minute) }
}

/// A suggestion as the user would see it.
struct Shown {
    let title: String
    let days: Set<String>
    let times: Set<String>
    let place: String?
    let quote: String

    init(_ plan: Plan) {
        title = plan.title
        days = Set(plan.days.map(\.text))
        times = Set((plan.time?.options ?? []).map(\.text))
        place = plan.place
        quote = plan.quote
    }

    var text: String {
        "\(title) | \(days.list) | \(times.isEmpty ? "all day" : times.list) | "
            + "\(place ?? "no place") | \(quote)"
    }
}

extension Set<String> {
    var list: String { sorted().joined(separator: " or ") }
}

/// How the days or the times of one suggestion compare with the call.
enum Reading: String, CaseIterable {
    case right
    case askedThoughClear = "asked although clear"
    case guessed = "guessed although open"
    case wrong = "wrong without asking"
    case badChoices = "asked without offering the right one"

    /// An empty set is an answer too: nobody said a time.
    init(expected: Set<String>, shown: Set<String>) {
        let asks = shown.count > 1
        self =
            if expected.count > 1 {
                asks
                    ? (shown.isSuperset(of: expected) ? .right : .badChoices)
                    : (shown.isSubset(of: expected) ? .guessed : .wrong)
            } else if shown == expected {
                .right
            } else if asks {
                shown.isSuperset(of: expected) ? .askedThoughClear : .badChoices
            } else {
                .wrong
            }
    }
}

extension Exam.Expected {
    func hasRightTitle(_ shown: Shown) -> Bool {
        (title?.contains { shown.title.contains($0) } ?? true)
            && !(notTitle?.contains { shown.title.contains($0) } ?? false)
    }

    func hasRightPlace(_ shown: Shown) -> Bool {
        guard let place else { return true }
        guard let shownPlace = shown.place else { return place.isEmpty }
        return place.contains { shownPlace.contains($0) }
    }

    /// Zero when the suggestion is about something else.
    func likeness(_ shown: Shown) -> Int {
        let sameTitle = title != nil && hasRightTitle(shown)
        let sameDay = !shown.days.isDisjoint(with: days)
        guard sameTitle || sameDay else { return 0 }
        return (sameTitle ? 4 : 0) + (sameDay ? 3 : 0)
            + (Reading(expected: Set(days), shown: shown.days) == .right ? 1 : 0)
            + (Reading(expected: Set(times), shown: shown.times) == .right ? 1 : 0)
    }

    var text: String {
        "\(title?.joined(separator: "/") ?? "any title") | \(Set(days).list) | "
            + "\(times.isEmpty ? "all day" : Set(times).list) | "
            + (place.map { $0.isEmpty ? "no place" : $0.joined(separator: "/") } ?? "any place")
    }
}

struct Score {
    var expected = 0
    var caught = 0
    var extra = 0
    var duplicates = 0
    var days: [Reading: Int] = [:]
    var times: [Reading: Int] = [:]
    var titlesRight = 0
    var placesRight = 0
    var placesScored = 0
    var failures = 0
    var seconds: [Double] = []
    var isRightCall: [Bool] = []

    /// Adds one call and returns a line for everything that is wrong with it.
    mutating func add(_ expected: [Exam.Expected], _ shown: [Shown]) -> [String] {
        var problems: [String] = []
        let pairs = Self.pairs(expected, shown)
        self.expected += expected.count
        for (index, plan) in expected.enumerated() {
            guard let match = pairs[index] else {
                problems.append("MISSED \(plan.text)")
                continue
            }
            let shown = shown[match]
            caught += 1
            var wrong: [String] = []
            let day = Reading(expected: Set(plan.days), shown: shown.days)
            let time = Reading(expected: Set(plan.times), shown: shown.times)
            days[day, default: 0] += 1
            times[time, default: 0] += 1
            if day != .right { wrong.append("DAY \(day.rawValue)") }
            if time != .right { wrong.append("TIME \(time.rawValue)") }
            if plan.hasRightTitle(shown) { titlesRight += 1 } else { wrong.append("TITLE") }
            if plan.place != nil { placesScored += 1 }
            if !plan.hasRightPlace(shown) {
                wrong.append("PLACE")
            } else if plan.place != nil {
                placesRight += 1
            }
            if !wrong.isEmpty {
                problems.append(
                    "\(wrong.joined(separator: ", "))\n      expected \(plan.text)\n"
                        + "      shown    \(shown.text)")
            }
        }
        for (index, suggestion) in shown.enumerated() where !pairs.values.contains(index) {
            let isDuplicate = expected.contains { $0.likeness(suggestion) > 0 }
            extra += 1
            if isDuplicate { duplicates += 1 }
            problems.append("EXTRA\(isDuplicate ? " (duplicate)" : "") \(suggestion.text)")
        }
        isRightCall.append(problems.isEmpty)
        return problems
    }

    /// The likeliest suggestion for each expected plan, best pairs first.
    private static func pairs(_ expected: [Exam.Expected], _ shown: [Shown]) -> [Int: Int] {
        let candidates = expected.indices.flatMap { plan in
            shown.indices.map {
                (plan: plan, shown: $0, points: expected[plan].likeness(shown[$0]))
            }
        }
        var pairs: [Int: Int] = [:]
        for pair in candidates.sorted(by: { $0.points > $1.points })
        where pair.points > 0 && pairs[pair.plan] == nil && !pairs.values.contains(pair.shown) {
            pairs[pair.plan] = pair.shown
        }
        return pairs
    }

    func printTotals() {
        func row(_ readings: [Reading: Int]) -> String {
            Reading.allCases.map { "\($0.rawValue) \(readings[$0] ?? 0)" }.joined(separator: ", ")
        }
        print("\n=== Totals")
        print("Calls:  \(isRightCall.count), all right \(isRightCall.count(where: \.self))")
        print("Plans:  \(expected), caught \(caught), missed \(expected - caught)")
        print("Extra:  \(extra), of which duplicates \(duplicates)")
        print("Days:   \(row(days))")
        print("Times:  \(row(times))")
        print("Titles: right \(titlesRight), wrong \(caught - titlesRight)")
        print("Places: right \(placesRight), wrong \(placesScored - placesRight)")
        if failures > 0 { print("Calls the model failed on: \(failures)") }
        let sorted = seconds.sorted()
        if let slowest = sorted.last {
            let usual = sorted[sorted.count / 2]
            print(String(format: "Time:   usual %.1f s, slowest %.1f s", usual, slowest))
        }
    }
}

struct Options {
    var file = ""
    /// Also prints calls that are right.
    var showsAll = false
    /// Beginnings of the ids to run, or empty for every call.
    var only: [String] = []

    /// Reads the answers from this file instead of asking the model.
    var answers: String?
    var saveAnswers: String?

    init(_ arguments: [String]) {
        var rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--all": showsAll = true
            case "--only": only = rest.popFirst()?.split(separator: ",").map(String.init) ?? []
            case "--answers": answers = rest.popFirst()
            case "--save-answers": saveAnswers = rest.popFirst()
            default: file = argument
            }
        }
    }
}

@main
struct Scorer {
    static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let options = Options(Array(CommandLine.arguments.dropFirst()))
        let data = try Data(contentsOf: URL(filePath: options.file))
        let exam = try JSONDecoder().decode(Exam.self, from: data)
        let given = try options.answers.map {
            try JSONDecoder().decode(
                [String: [Answered]].self, from: Data(contentsOf: URL(filePath: $0)))
        }
        var answers: [String: [Answered]] = [:]
        var score = Score()
        for call in exam.calls
        where options.only.isEmpty || options.only.contains(where: call.id.hasPrefix) {
            var transcript = CallCueCore.Transcript()
            for (index, line) in call.lines.enumerated() {
                transcript.add(
                    .init(
                        speaker: line[0] == "我" ? .user : .other, start: Double(index),
                        text: line[1]),
                    isFinal: true)
            }
            let today = try day(call.today ?? exam.today)
            let start = ContinuousClock.now
            var shown: [Shown] = []
            var notes: [String] = []
            do {
                let given = given.map { $0[call.id] ?? [] }
                let result = try await PlanDetector().plans(in: transcript, on: today) { whole in
                    if let given { return given.compactMap(\.found) }
                    return try await PlanDetector.find(in: whole)
                } settle: { draft, whole in
                    let same = given?.filter { $0.title == draft.found.title } ?? []
                    // Two plans can have one title.
                    let ready = (same.first { $0.found?.lines == draft.found.lines } ?? same.first)?
                        .outcome(of: draft)
                    let outcome =
                        if let ready { ready } else {
                            try await PlanDetector.outcome(of: draft, in: whole)
                        }
                    answers[call.id, default: []].append(Answered(draft.found, outcome))
                    return outcome
                }
                shown = result.plans.map(Shown.init)
                notes = result.undated.map { "mentioned without a day: \($0)" }
            } catch {
                score.failures += 1
                notes = ["FAILED \(error.localizedDescription)"]
            }
            score.seconds.append((ContinuousClock.now - start) / .seconds(1))
            var problems = score.add(call.plans, shown)
            if options.showsAll, problems.isEmpty { problems = shown.map { "right \($0.text)" } }
            guard !(problems + notes).isEmpty || options.showsAll else { continue }
            print("\n[\(call.id)]")
            for line in problems + notes { print("  \(line)") }
        }
        score.printTotals()
        if let file = options.saveAnswers {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(answers).write(to: URL(filePath: file))
        }
    }

    private static func day(_ text: String) throws -> PlanDay {
        PlanDay(
            try Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day().parse(text),
            timeZone: .gmt)
    }
}
