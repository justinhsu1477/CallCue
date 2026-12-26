import Foundation

/// A plan offered to the user, who decides whether it goes on the calendar.
public struct Suggestion: Codable, Identifiable, Sendable {
    public let id: UUID
    public var plan: Plan
    /// The invented conversation it came from, or nil for a real call.
    public let sampleID: String?

    public init(plan: Plan, sampleID: String?) {
        id = UUID()
        self.plan = plan
        self.sampleID = sampleID
    }
}

/// Suggestions the user has not decided on and whose day has not passed.
public struct PendingList: Codable, Sendable {
    public private(set) var suggestions: [Suggestion] = []

    public init() {}

    public mutating func add(_ suggestion: Suggestion) {
        suggestions.append(suggestion)
        suggestions.sort { $0.plan.days[0] < $1.plan.days[0] }
    }

    public mutating func remove(_ id: Suggestion.ID) {
        suggestions.removeAll { $0.id == id }
    }

    /// Trying the same sample again replaces its earlier suggestions instead of piling up.
    public mutating func removeSample(_ sampleID: String) {
        suggestions.removeAll { $0.sampleID == sampleID }
    }

    public mutating func removePassed(today: PlanDay) {
        suggestions.removeAll { $0.plan.hasPassed(today: today) }
    }

    public mutating func choose(_ day: PlanDay, for id: Suggestion.ID) {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[index].plan.choose(day)
    }

    public mutating func choose(_ clock: ClockTime, for id: Suggestion.ID) {
        guard let index = suggestions.firstIndex(where: { $0.id == id }) else { return }
        suggestions[index].plan.choose(clock)
    }

    public subscript(id: Suggestion.ID) -> Suggestion? {
        suggestions.first { $0.id == id }
    }
}
