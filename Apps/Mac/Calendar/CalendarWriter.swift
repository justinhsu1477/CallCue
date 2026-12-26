import CallCueCore
import EventKit

/// Adds events to the user's default calendar. It can only add, never read (ADR-0005).
@MainActor
final class CalendarWriter {
    private let store = EKEventStore()

    /// macOS asks the user the first time only.
    func requestAccess() async throws {
        let granted = try? await store.requestWriteOnlyAccessToEvents()
        guard granted == true else { throw CalendarError.notAllowed }
    }

    /// The quote stays out of the event, because calendars often sync to other devices.
    func add(_ plan: Plan) throws {
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw CalendarError.noCalendar
        }
        guard !plan.needsChoice else { throw CalendarError.notSaved }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = plan.title
        event.location = plan.place
        if let start = plan.start() {
            event.startDate = start
            event.endDate = start.addingTimeInterval(Plan.defaultDuration)
        } else {
            let day = plan.day?.date()
            event.isAllDay = true
            event.startDate = day
            event.endDate = day
        }
        do {
            try store.save(event, span: .thisEvent)
        } catch {
            throw CalendarError.notSaved
        }
    }
}

enum CalendarError: LocalizedError {
    case notAllowed
    case noCalendar
    case notSaved

    var errorDescription: String? {
        switch self {
        case .notAllowed:
            "還沒加入：CallCue 沒有行事曆權限。請到「系統設定 → 隱私權與安全性 → 行事曆」允許，再按一次「加入」。"
        case .noCalendar: "還沒加入：找不到預設行事曆。請先在「行事曆」App 裡設定。"
        case .notSaved: "還沒加入：行事曆沒有存成功。請再按一次「加入」。"
        }
    }
}
