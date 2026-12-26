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
    /// Why the list from the last launch is missing, until the user has read it.
    private(set) var loadProblem: String?
    /// Set while the latest change is not saved.
    private(set) var saveProblem: String?

    private let findPlans: (Transcript, PlanDay) async throws -> CallPlans
    private let calendar: CalendarAccess
    private let store: SuggestionStore
    private let logger = Logger(subsystem: "CallCue", category: "suggestions")

    /// How the desk reaches the calendar. `App` connects it to EventKit.
    struct CalendarAccess {
        let request: () async throws -> Void
        let add: (Plan) throws -> Void
    }

    /// - Parameter findPlans: Takes the transcript and the day of the call.
    init(
        findPlans: @escaping (Transcript, PlanDay) async throws -> CallPlans,
        calendar: CalendarAccess, store: SuggestionStore
    ) {
        self.findPlans = findPlans
        self.calendar = calendar
        self.store = store
        do {
            pending = try store.load()
        } catch .unreadable {
            loadProblem = "讀不到之前的待處理清單。檔案還在，但這次的變更不會存檔。請關掉 CallCue 再打開一次。"
        } catch {
            loadProblem = "之前的待處理清單壞了，沒辦法復原，已經清掉。"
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

    func dismissLoadProblem() {
        loadProblem = nil
    }

    /// Reviewing again replaces the sample's suggestions, so it waits while one is being added.
    func canReview(_ sample: SampleCall) -> Bool {
        if case .finding = reviews[sample.id] { return false }
        return !pending.suggestions.contains {
            $0.sampleID == sample.id && progress[$0.id] == .adding
        }
    }

    /// Reviews an invented conversation exactly as a finished call will be reviewed.
    func review(_ sample: SampleCall) {
        guard canReview(sample) else { return }
        reviews[sample.id] = .finding
        // Taken now, because midnight may pass before the model answers.
        let today = PlanDay(.now)
        Task {
            reviews[sample.id] = await review(sample.transcript, on: today, sampleID: sample.id)
        }
    }

    /// The transcript lives only as long as this call. The suggestions are all that remains.
    private func review(
        _ transcript: Transcript, on today: PlanDay, sampleID: SampleCall.ID?
    ) async -> Review {
        do {
            let result = try await findPlans(transcript, today)
            let suggestions = result.plans.map { Suggestion(plan: $0, sampleID: sampleID) }
            if let sampleID { pending.removeSample(sampleID) }
            for suggestion in suggestions { pending.add(suggestion) }
            savePending()
            logger.info("Call reviewed, suggestions: \(suggestions.count)")
            return .found(suggestions, undated: result.undated)
        } catch {
            logger.error("Review failed: \(type(of: error), privacy: .public)")
            return .failed(Self.message(for: error))
        }
    }

    func choose(_ day: PlanDay, for id: Suggestion.ID) {
        guard progress[id] != .adding else { return }
        pending.choose(day, for: id)
        savePending()
    }

    func choose(_ clock: ClockTime, for id: Suggestion.ID) {
        guard progress[id] != .adding else { return }
        pending.choose(clock, for: id)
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
        guard progress[id] != .adding, progress[id] != .added, progress[id] != .ignored else {
            return
        }
        if let suggestion = pending[id], suggestion.plan.needsChoice { return }
        progress[id] = .adding
        Task {
            do {
                try await calendar.request()
                // The permission prompt can stay open for long. Meanwhile the day may have passed.
                guard let suggestion = pending[id] else { throw AddingError.noLongerPending }
                try addNow(suggestion)
                progress[id] = .added
                lastAddedTitle = suggestion.plan.title
                logger.info("Event added")
            } catch {
                progress[id] = .failed(Self.message(for: error))
                logger.error("Adding failed: \(type(of: error), privacy: .public)")
            }
        }
    }

    private func addNow(_ suggestion: Suggestion) throws {
        pending.remove(suggestion.id)
        guard savePending() else {
            pending.add(suggestion)
            throw AddingError.listNotSaved
        }
        do {
            try calendar.add(suggestion.plan)
        } catch {
            pending.add(suggestion)
            savePending()
            throw error
        }
    }

    private func removePassed() {
        pending.removePassed(today: PlanDay(.now))
        savePending()
    }

    @discardableResult
    private func savePending() -> Bool {
        do {
            try store.save(pending)
            saveProblem = nil
            return true
        } catch {
            saveProblem = "待處理清單沒有存成功。關掉 CallCue 後，這次的變更可能不見。"
            return false
        }
    }

    /// Only messages written for the user. A system message would be in no plain words.
    private static func message(for error: any Error) -> String {
        (error as? any LocalizedError)?.errorDescription ?? "發生沒預期的問題，請再試一次。"
    }
}

private enum AddingError: LocalizedError {
    case noLongerPending
    case listNotSaved

    var errorDescription: String? {
        switch self {
        case .noLongerPending: "還沒加入：這則建議已經不在待處理清單裡。"
        case .listNotSaved: "還沒加入：待處理清單存不起來。請再按一次「加入」。"
        }
    }
}
