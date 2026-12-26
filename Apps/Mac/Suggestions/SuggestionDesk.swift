import CallCueCore
import Foundation
import OSLog
import Observation

/// Takes a finished call, offers its plans as suggestions and carries out what the user decides.
@MainActor
@Observable
final class SuggestionDesk {
    /// What became of one finished call.
    enum Review {
        case finding
        case found([Suggestion], undated: [String])
        case failed(String)
    }

    enum Progress: Equatable {
        case adding
        case added
        case ignored
        case failed(String)
    }

    private(set) var pending = PendingList()
    /// The latest review of each sample conversation.
    private(set) var reviews: [SampleCall.ID: Review] = [:]
    private(set) var progress: [Suggestion.ID: Progress] = [:]
    private(set) var lastAddedTitle: String?
    private(set) var problem: String?

    private let findPlans: (Transcript) async throws -> CallPlans
    private let calendar: CalendarAccess
    private let store = SuggestionStore()
    private let logger = Logger(subsystem: "CallCue", category: "suggestions")

    /// How the desk reaches the calendar. `App` connects it to EventKit.
    struct CalendarAccess {
        let request: () async throws -> Void
        let add: (Plan) throws -> Void
    }

    init(
        findPlans: @escaping (Transcript) async throws -> CallPlans, calendar: CalendarAccess
    ) {
        self.findPlans = findPlans
        self.calendar = calendar
        do {
            pending = try store.load()
        } catch {
            problem = "讀不到之前的待處理清單。"
        }
        removePassed()
    }

    /// Drops suggestions whose day is over, now and after every midnight.
    func watchForPassedDays() async {
        for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged)
            .map({ _ in })
        {
            removePassed()
        }
    }

    /// Reviews an invented conversation exactly as a finished call will be reviewed.
    func review(_ sample: SampleCall) {
        if case .finding = reviews[sample.id] { return }
        reviews[sample.id] = .finding
        Task { reviews[sample.id] = await review(sample.transcript, sampleID: sample.id) }
    }

    /// The transcript lives only as long as this call. The suggestions are all that remains.
    private func review(_ transcript: Transcript, sampleID: SampleCall.ID?) async -> Review {
        do {
            let result = try await findPlans(transcript)
            let suggestions = result.plans.map { Suggestion(plan: $0, sampleID: sampleID) }
            if let sampleID { pending.removeSample(sampleID) }
            for suggestion in suggestions { pending.add(suggestion) }
            savePending()
            logger.info("Call reviewed, suggestions: \(suggestions.count)")
            return .found(suggestions, undated: result.undated)
        } catch {
            logger.error("Review failed: \(type(of: error), privacy: .public)")
            return .failed(error.localizedDescription)
        }
    }

    func chooseHour(_ hour: Int, for id: Suggestion.ID) {
        guard progress[id] != .adding else { return }
        pending.chooseHour(hour, for: id)
        savePending()
    }

    func ignore(_ id: Suggestion.ID) {
        guard progress[id] != .adding else { return }
        progress[id] = .ignored
        pending.remove(id)
        savePending()
    }

    /// Creates at most one event. CallCue cannot read the calendar to check for duplicates, so a
    /// suggestion leaves the saved list before its event is written, and returns only on failure.
    func add(_ id: Suggestion.ID) {
        guard progress[id] != .adding,
            let suggestion = pending.suggestions.first(where: { $0.id == id }),
            !suggestion.plan.needsTimeChoice
        else { return }
        progress[id] = .adding
        Task {
            do {
                try await calendar.request()
                pending.remove(id)
                do {
                    try store.save(pending)
                    try calendar.add(suggestion.plan)
                } catch {
                    pending.add(suggestion)
                    savePending()
                    throw error
                }
                progress[id] = .added
                lastAddedTitle = suggestion.plan.title
                logger.info("Event added")
            } catch {
                progress[id] = .failed(error.localizedDescription)
                logger.error("Adding failed: \(type(of: error), privacy: .public)")
            }
        }
    }

    private func removePassed() {
        pending.removePassed(now: .now, calendar: .current)
        savePending()
    }

    private func savePending() {
        do {
            try store.save(pending)
        } catch {
            problem = "待處理清單沒有存成功。關掉 CallCue 後，這次的變更可能不見。"
        }
    }
}
