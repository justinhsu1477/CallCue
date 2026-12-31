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
        // "火鍋" in "晚上七點的火鍋" is no place, even when the second report says so.
        place = place ?? other.place.flatMap { title.contains($0) ? nil : $0 }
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
    public private(set) var place: String
    /// Positions in `Transcript.lines`.
    public private(set) var lines: ClosedRange<Int>

    public init(title: String, place: String, lines: ClosedRange<Int>) {
        self.title = title
        self.place = place
        self.lines = lines
    }

    func hasSameTitle(as other: FoundPlan) -> Bool {
        title.contains(other.title) || other.title.contains(title)
    }

    mutating func end(at line: Int) {
        lines = lines.lowerBound...line
    }

    mutating func join(_ other: FoundPlan) {
        if place.isEmpty { place = other.place }
        lines =
            min(
                lines.lowerBound, other.lines.lowerBound)...max(
                lines.upperBound, other.lines.upperBound)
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
                // Of two reports of one plan, the one about more of the call knows its title better.
                let (old, new) = (kept[same].draft.found.lines, draft.found.lines)
                if outcome.ending != .detail, old != new, !plan.title.contains(/見面|碰面|會面/),
                    new.lowerBound <= old.lowerBound, old.upperBound <= new.upperBound
                {
                    var wider = plan
                    wider.fillIn(from: kept[same].plan)
                    kept[same] = (draft, wider)
                } else {
                    kept[same].plan.fillIn(from: plan)
                }
            } else {
                kept.append((draft, plan))
            }
        }
        plans = kept.map(\.plan).sorted { $0.days[0] < $1.days[0] }
        // The model sometimes reports a part of a plan as a second one without a day.
        self.undated = undated.filter { draft in
            !draft.isVague && !draft.isPast && !kept.contains { $0.draft.isClose(to: draft) }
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
