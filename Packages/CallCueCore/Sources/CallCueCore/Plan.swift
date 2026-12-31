import Foundation

/// Something both people agreed to do on a day in the future.
public struct Plan: Codable, Hashable, Sendable {
    /// How long an event lasts when only its start was mentioned.
    public static let defaultDuration: TimeInterval = 3600

    public let title: String
    public private(set) var place: String?
    /// The line of the transcript that best proves the plan. The only words kept from a call.
    public let quote: String
    /// Every day named for the plan, earliest first. More than one when the lines disagree, as when
    /// a plan is moved.
    public let days: [PlanDay]
    /// Nil while the user still has to pick one of `days`.
    public private(set) var day: PlanDay?
    /// Nil when no time was mentioned, which makes it an all-day event.
    public private(set) var time: PlanTime?

    /// Returns nil when the call names no day for the plan.
    init?(_ draft: PlanDraft, _ outcome: PlanOutcome, others: [PlanOutcome]) {
        let days = draft.days(outcome, others: others)
        guard !days.isEmpty else { return nil }
        self.days = days
        day = days.count == 1 ? days[0] : nil
        time = PlanTime(draft.times(outcome, on: days, others: others))
        title = draft.title
        place = draft.place
        quote = draft.quote(days: days, time: time)
    }

    /// Takes what a second report of the same plan knows better.
    mutating func fillIn(from other: Plan) {
        place = place ?? other.place
        if let better = other.time,
            time.map({
                better.options.count < $0.options.count
                    && Set(better.options).isSubset(of: $0.options)
            }) ?? true
        {
            time = better
        }
    }

    public mutating func choose(_ day: PlanDay) {
        if days.contains(day) { self.day = day }
    }

    public mutating func choose(_ clock: ClockTime) {
        time?.choose(clock)
    }

    /// Whether the user still has to say which day or which reading of the time is right.
    public var needsChoice: Bool { day == nil || time.map { $0.chosen == nil } ?? false }

    /// When the event starts, or nil for an all-day plan or while a choice is still open.
    public func start(timeZone: TimeZone = .current) -> Date? {
        guard let day, let clock = time?.chosen else { return nil }
        return day.adding(days: clock.hour / 24)
            .date(hour: clock.hour % 24, minute: clock.minute, timeZone: timeZone)
    }

    /// A plan stays on the pending list through its own day.
    public func hasPassed(today: PlanDay) -> Bool {
        (day ?? days.last).map { $0 < today } ?? true
    }
}

/// What the model reports about a plan. It points at lines and never states a date or time.
public struct FoundPlan: Sendable {
    public let title: String
    public let place: String
    /// Positions in `Transcript.lines`.
    public let lines: ClosedRange<Int>

    public init(title: String, place: String, lines: ClosedRange<Int>) {
        self.title = title
        self.place = place
        self.lines = lines
    }

    /// Joins plans with the same title. A plan that moved is sometimes reported once per day.
    static func joined(_ found: [FoundPlan]) -> [FoundPlan] {
        found.reduce(into: []) { result, plan in
            let same = result.firstIndex {
                $0.title.contains(plan.title) || plan.title.contains($0.title)
            }
            guard let same else { return result.append(plan) }
            let old = result[same]
            result[same] = FoundPlan(
                title: old.title, place: old.place.isEmpty ? plan.place : old.place,
                lines: min(
                    old.lines.lowerBound, plan.lines.lowerBound)...max(
                        old.lines.upperBound, plan.lines.upperBound))
        }
    }
}

/// Everything worth telling the user about one finished call.
public struct CallPlans: Sendable {
    public let plans: [Plan]
    /// Titles of plans whose day could not be worked out.
    public let undated: [String]

    /// - Parameter settled: Each draft with how it ended in the call.
    public init(_ settled: [(draft: PlanDraft, outcome: PlanOutcome)]) {
        var kept: [(draft: PlanDraft, plan: Plan)] = []
        var undated: [PlanDraft] = []
        for (index, (draft, outcome)) in settled.enumerated() {
            let others = settled.indices.filter { $0 != index }.map { settled[$0] }
                .filter { $0.outcome.ending != .fellThrough }
            guard
                outcome.ending != .fellThrough
                    || draft.isConfirmedAtTheEnd(outcome, others: others)
            else { continue }
            guard let plan = Plan(draft, outcome, others: others.map(\.outcome)) else {
                undated.append(draft)
                continue
            }
            let same = kept.firstIndex {
                draft.isDetail(outcome, on: plan.days, of: $0.plan, in: $0.draft)
                    || Self.isSame($0.plan, plan, areClose: $0.draft.isClose(to: draft))
            }
            if let same {
                kept[same].plan.fillIn(from: plan)
            } else {
                kept.append((draft, plan))
            }
        }
        plans = kept.map(\.plan).sorted { $0.days[0] < $1.days[0] }
        // The model sometimes reports a part of a plan as a second one without a day.
        self.undated = undated.filter { draft in
            !draft.isVague && !kept.contains { $0.draft.isClose(to: draft) }
        }.map(\.title)
    }

    /// Whether the model reported one plan twice, such as an exhibition and the coffee after it.
    private static func isSame(_ a: Plan, _ b: Plan, areClose: Bool) -> Bool {
        guard a.days == b.days else { return false }
        if let timeA = a.time, let timeB = b.time {
            return TimeChoice(readings: timeA.options).matches(timeB.options)
        }
        return areClose
    }
}
