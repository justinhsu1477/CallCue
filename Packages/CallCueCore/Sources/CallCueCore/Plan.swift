import Foundation

/// Something both people agreed to do on a day in the future.
public struct Plan: Codable, Hashable, Sendable {
    /// How long an event lasts when only its start was mentioned.
    public static let defaultDuration: TimeInterval = 3600

    public let title: String
    public let place: String?
    /// The line of the transcript that best proves the plan. The only words kept from a call.
    public let quote: String
    /// Midnight at the start of the day.
    public let day: Date
    /// Nil when no time was mentioned, which makes it an all-day event.
    public var time: PlanTime?

    /// Works out the day and time from what was said. Returns nil when the words name no day.
    ///
    /// The day and the time are often in different lines, such as a question and its reply. In both
    /// cases the last one mentioned counts, because that is what the two people settled on.
    init?(_ found: FoundPlan, in transcript: Transcript, today: Date, calendar: Calendar) {
        let words = transcript.lines.indices.filter(found.lines.contains).map {
            transcript.lines[$0].text
        }
        let days = words.compactMap { line in
            SpokenDate(in: line, today: today, calendar: calendar).map { (line: line, date: $0) }
        }
        guard let last = days.last else { return nil }
        title = found.title
        // The model may join two places or answer with a time. Keeps only a place someone said.
        let places = [found.place[...]] + found.place.split { "，,、 ".contains($0) }
        place = places.first { place in
            !place.isEmpty && words.contains { $0.contains(place) }
                && SpokenDate(in: String(place), today: today, calendar: calendar) == nil
                && PlanTime(in: String(place), dayPeriod: nil) == nil
        }.map(String.init)
        quote = last.line
        day = last.date.day
        // "禮拜天中午好嗎" answered by "好，禮拜天十二點" is noon.
        let period = days.filter { $0.date.day == last.date.day }
            .compactMap { PlanTime.period(at: $0.date.end, in: $0.line) }.last
        time = words.compactMap { PlanTime(in: $0, dayPeriod: period) }.last
    }

    /// Whether the user still has to say which reading of the time is right.
    public var needsTimeChoice: Bool { time.map { $0.hour == nil } ?? false }

    /// When the event starts, or nil for an all-day plan or while the time is unclear.
    public func start(calendar: Calendar) -> Date? {
        guard let time, let hour = time.hour,
            let date = calendar.date(byAdding: .day, value: hour / 24, to: day)
        else { return nil }
        return calendar.date(bySettingHour: hour % 24, minute: time.minute, second: 0, of: date)
    }

    /// A plan stays on the pending list through its own day.
    public func hasPassed(now: Date, calendar: Calendar) -> Bool {
        day < calendar.startOfDay(for: now)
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
}

/// Everything worth telling the user about one finished call.
public struct CallPlans: Sendable {
    public let plans: [Plan]
    /// Titles of plans whose day could not be worked out.
    public let undated: [String]

    public init(_ found: [FoundPlan], in transcript: Transcript, today: Date, calendar: Calendar) {
        let read = found.filter { transcript.lines.indices.contains($0.lines.lowerBound) }
            .map { ($0, Plan($0, in: transcript, today: today, calendar: calendar)) }
        plans = read.compactMap(\.1).sorted { $0.day < $1.day }
        // The model sometimes reports the goodbye after a plan as a second plan without a day.
        let known = read.filter { $0.1 != nil }.map(\.0)
        undated = read.filter { found, plan in
            plan == nil
                && !known.contains {
                    $0.title == found.title || (!found.place.isEmpty && $0.place == found.place)
                }
        }.map(\.0.title)
    }
}
