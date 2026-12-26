import Foundation

/// Something both people agreed to do on a day in the future.
public struct Plan: Codable, Hashable, Sendable {
    /// How long an event lasts when only its start was mentioned.
    public static let defaultDuration: TimeInterval = 3600

    public let title: String
    public let place: String?
    /// The line of the transcript that best proves the plan. The only words kept from a call.
    public let quote: String
    /// Every day named for the plan, earliest first. More than one when the lines disagree, as when
    /// a plan is moved.
    public let days: [PlanDay]
    /// Nil while the user still has to pick one of `days`.
    public private(set) var day: PlanDay?
    /// Nil when no time was mentioned, which makes it an all-day event.
    public private(set) var time: PlanTime?

    /// Works out the day and time from what was said. Returns nil when the words name no day.
    ///
    /// The day and the time are often in different lines, such as a question and its reply. Of
    /// several times the last one counts, because that is what the two people settled on.
    init?(_ found: FoundPlan, in transcript: Transcript, today: PlanDay) {
        let lines = transcript.lines.indices.filter(found.lines.contains).map {
            SpokenLine(transcript.lines[$0].text, today: today)
        }
        guard let quoted = lines.last(where: { line in line.days.contains { $0.day != nil } })
        else { return nil }
        title = found.title
        // The model may join two places or answer with a time. Keeps only a place someone said.
        let places = [found.place[...]] + found.place.split { "，,、 ".contains($0) }
        place = places.first { place in
            let words = SpokenLine(String(place), today: today)
            return !place.isEmpty && lines.contains { $0.text.contains(place) }
                && words.days.isEmpty && words.times.isEmpty
        }.map(String.init)
        quote = quoted.text
        days = Set(lines.flatMap { $0.days.compactMap(\.day) }).sorted()
        day = days.count == 1 ? days[0] : nil
        time = Self.time(in: lines)
    }

    /// A time without a period takes the one spoken with the day, so "禮拜五晚上" answered by "好，七點"
    /// is 19:00. Unless every period that could apply agrees, the user decides.
    private static func time(in lines: [SpokenLine]) -> PlanTime? {
        let all = lines.flatMap(\.times)
        let certain = all.filter { !$0.isDoubtful }
        guard let last = certain.last ?? all.last else { return nil }
        if let period = last.period {
            return PlanTime(hours: PlanTime.hours(last.hour, period: period), minute: last.minute)
        }
        let dayPeriods = lines.flatMap { $0.dayPeriods(for: last.hour) }
        let hourPeriods = all.filter { $0.hour == last.hour }.compactMap(\.period)
        let readings = Set(
            (dayPeriods + hourPeriods).map { PlanTime.hours(last.hour, period: $0) })
        let agreed = dayPeriods.isEmpty || readings.count != 1 ? nil : readings.first
        return PlanTime(
            hours: agreed ?? PlanTime.hours(last.hour, period: nil), minute: last.minute)
    }

    public mutating func choose(_ day: PlanDay) {
        if days.contains(day) { self.day = day }
    }

    public mutating func choose(hour: Int) {
        time?.choose(hour: hour)
    }

    /// Whether the user still has to say which day or which reading of the time is right.
    public var needsChoice: Bool { day == nil || time.map { $0.hour == nil } ?? false }

    /// When the event starts, or nil for an all-day plan or while a choice is still open.
    public func start(timeZone: TimeZone = .current) -> Date? {
        guard let day, let time, let hour = time.hour else { return nil }
        return day.adding(days: hour / 24)
            .date(hour: hour % 24, minute: time.minute, timeZone: timeZone)
    }

    /// A plan stays on the pending list through its own day.
    public func hasPassed(today: PlanDay) -> Bool {
        (day ?? days.last).map { $0 < today } ?? true
    }
}

/// A line of the transcript with the days and times named in it.
private struct SpokenLine {
    let text: String
    let days: [SpokenDate]
    let times: [SpokenTime]

    init(_ text: String, today: PlanDay) {
        self.text = text
        days = SpokenDate.all(in: text, today: today)
        times = SpokenTime.all(in: text, days: days)
    }

    /// Periods spoken right after a day, as in "禮拜五晚上". One that belongs to another hour does not
    /// count: "禮拜五早上九點開會，七點吃飯" says nothing about seven.
    func dayPeriods(for hour: Int) -> [String] {
        days.filter { $0.day != nil }.compactMap { day in
            let period = /的?(凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|半夜|[早晚](?!一?[點点]))/
            guard let match = text[day.range.upperBound...].prefixMatch(of: period) else {
                return nil
            }
            let owner = times.first { $0.range.overlaps(match.range) }
            return owner.map { $0.hour == hour } ?? true ? String(match.output.1) : nil
        }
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

    public init(_ found: [FoundPlan], in transcript: Transcript, today: PlanDay) {
        let read = found.filter { transcript.lines.indices.contains($0.lines.lowerBound) }
            .map { ($0, Plan($0, in: transcript, today: today)) }
        plans = read.compactMap(\.1).sorted { $0.days[0] < $1.days[0] }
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
