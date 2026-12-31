import Foundation

/// A day on the calendar, without a time zone, so that a plan stays on its day when the Mac travels.
///
/// Always Gregorian, whatever calendar the Mac is set to show.
public struct PlanDay: Codable, Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// Returns nil for a day that does not exist, such as 31 February.
    init?(year: Int, month: Int, day: Int) {
        let parts = DateComponents(year: year, month: month, day: day)
        guard parts.isValidDate(in: Self.arithmetic) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day it is at a moment in a time zone.
    public init(_ date: Date, timeZone: TimeZone = .current) {
        let parts = Self.calendar(timeZone)
            .dateComponents([.year, .month, .day], from: date)
        year = parts.year!
        month = parts.month!
        day = parts.day!
    }

    public static func calendar(_ timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// A moment on this day.
    public func date(hour: Int = 0, minute: Int = 0, timeZone: TimeZone = .current) -> Date? {
        Self.calendar(timeZone).date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))
    }

    public static func < (a: PlanDay, b: PlanDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    // Days are counted in GMT, where every day has 24 hours.
    private static let arithmetic = calendar(.gmt)
    private var moment: Date { date(timeZone: .gmt)! }

    func adding(days: Int) -> PlanDay {
        PlanDay(moment.addingTimeInterval(Double(days) * 86400), timeZone: .gmt)
    }

    func days(until other: PlanDay) -> Int {
        Int((other.moment.timeIntervalSince(moment) / 86400).rounded())
    }

    /// Days after Monday.
    public var weekday: Int { (Self.arithmetic.component(.weekday, from: moment) + 5) % 7 }

    /// The same day number in another month, or nil when that month is too short.
    func inMonth(offset: Int, day: Int) -> PlanDay? {
        let months = year * 12 + month - 1 + offset
        return PlanDay(year: months / 12, month: months % 12 + 1, day: day)
    }
}
