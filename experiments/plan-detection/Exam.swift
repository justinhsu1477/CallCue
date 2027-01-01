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
        var lines: [[String]]
        let plans: [Expected]
        /// What the rules show although it is wrong, while docs/known-problems.md lists it.
        let known: String?

        var transcript: Transcript {
            lines.enumerated().reduce(into: Transcript()) { transcript, line in
                transcript.add(
                    .init(
                        speaker: line.element[0] == "我" ? .user : .other,
                        start: Double(line.offset), text: line.element[1]),
                    isFinal: true)
            }
        }
    }

    struct Expected: Decodable {
        let title: [String]?
        let notTitle: [String]?
        let days: [String]
        let times: [String]
        let place: [String]?
    }

    /// The day of a call, which "明天" counts from.
    func today(of call: Call) throws -> PlanDay {
        PlanDay(
            try Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
                .parse(call.today ?? today),
            timeZone: .gmt)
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
