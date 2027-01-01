import CallCueCore

/// The days and times of a plan, as expected or as shown. Without a day nothing is shown.
struct Seen {
    let days: Set<String>
    let times: Set<String>

    var text: String {
        days.isEmpty ? "nothing" : "\(days.list) \(times.isEmpty ? "all day" : times.list)"
    }
}

/// A call with one plan, and what the rules make of it.
struct Trial {
    let name: String
    let known: String?
    let expected: Seen
    let draft: PlanDraft

    /// The model would report the plan. A right title and the whole call stand in for that.
    init(_ name: String, _ call: Exam.Call, today: PlanDay) {
        self.name = name
        known = call.known
        expected = Seen(days: Set(call.plans[0].days), times: Set(call.plans[0].times))
        let transcript = call.transcript.withWholeSentences
        let found = FoundPlan(
            title: call.plans[0].title?.first ?? "見面", place: "",
            lines: 0...(transcript.lines.count - 1))
        draft = PlanDraft.all([found], in: transcript, today: today)[0]
    }

    /// One line for each thing to say about the call, or none when all is right.
    var findings: [String] {
        let day = dayAnswers.first { $0.means.isSuperset(of: expected.days) }?.answer ?? .cannotTell
        let time = timeAnswers.first { $0.means.isSuperset(of: expected.times) }?.answer
        let seen = shown(day, time)
        let result = "\(name): expected \(expected.text), shown \(seen.text)"
        if verdict(seen) == .wrong {
            return [known == seen.text ? "KNOWN \(result)" : "RED \(result)\(whereToLook(seen))"]
        }
        var others: [(pick: String, seen: Seen)] = []
        for (means, answer) in dayAnswers {
            others.append((means.isEmpty ? "no day" : means.list, shown(answer, time)))
        }
        for (means, answer) in timeAnswers {
            others.append((means.isEmpty ? "no time" : means.list, shown(day, answer)))
        }
        let mistakes = others.filter { verdict($0.seen) == .wrong }
            .map { "\($0.seen.text) when the model picks \($0.pick)" }.joined(separator: ", ")

        var findings: [String] = []
        if known != nil {
            findings.append("REPAIRED \(name): remove \"known\", and its row in known-problems.md")
        }
        if verdict(seen) == .asks { findings.append("ASKS \(result)") }
        if !mistakes.isEmpty {
            findings.append("YELLOW \(name): expected \(expected.text), shown \(mistakes)")
        }
        return findings
    }

    // MARK: What the model can answer

    /// Each answer with the days it means. The app only asks when the day is not clear.
    private var dayAnswers: [(means: Set<String>, answer: PlanOutcome.Day)] {
        guard draft.needsDay else { return [([], .cannotTell)] }
        return (draft.mayMoveToUnknownDay ? [([], .unknown)] : []) + [([], .cannotTell)]
            + draft.dayChoices.map { ([$0.text], .day($0)) }
    }

    private var timeAnswers: [(means: Set<String>, answer: TimeChoice?)] {
        [([], nil)]
            + (draft.needsTime
                ? draft.timeChoices.map { (Set($0.readings.map(\.text)), $0) } : [])
    }

    // MARK: What the user sees

    private func shown(_ day: PlanOutcome.Day, _ time: TimeChoice?) -> Seen {
        let outcome = PlanOutcome(ending: .stands, day: day, time: time)
        let plan = CallPlans([(draft, outcome)]).plans.first.map(Shown.init)
        return Seen(days: plan?.days ?? [], times: plan?.times ?? [])
    }

    private enum Verdict { case right, asks, wrong }

    private func verdict(_ seen: Seen) -> Verdict {
        if seen.days.isEmpty { return expected.days.isEmpty ? .right : .wrong }
        let readings = [
            Reading(expected: expected.days, shown: seen.days),
            Reading(expected: expected.times, shown: seen.times),
        ]
        if readings.allSatisfy({ $0 == .right }) { return .right }
        return readings.allSatisfy { [.right, .askedThoughClear].contains($0) } ? .asks : .wrong
    }

    /// What was read, and the rules to look at: the ones that read the words when the right day or
    /// time is not among them, otherwise the ones that settle on what was agreed.
    private func whereToLook(_ seen: Seen) -> String {
        func rules(
            _ noun: String, _ expected: Set<String>, _ seen: Set<String>, read: [String], by: String
        ) -> String {
            let place =
                expected.isEmpty
                ? "PlanDraft.\(noun)s, or \(by) if one of these words is no \(noun)"
                : expected.isSubset(of: read)
                    ? "PlanDraft.\(noun)s" : "\(by), SpokenShift or PlanReading"
            return seen == expected ? "" : "\n  \(noun): look at \(place)"
        }
        let words =
            draft.dayWords.map { "\($0.words) = \($0.day.text)" }
            + draft.timeWords.map { "\($0.words) = \(Set($0.time.readings.map(\.text)).list)" }
        let day = rules(
            "day", expected.days, seen.days, read: draft.dayChoices.map(\.text),
            by: "SpokenDate, DayContext")
        let time = rules(
            "time", expected.times, seen.times,
            read: draft.timeChoices.flatMap(\.readings).map(\.text), by: "SpokenTime")
        return "\n  read \(words.joined(separator: ", "))\(day)\(seen.days.isEmpty ? "" : time)"
    }
}
