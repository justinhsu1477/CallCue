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
    /// The day and the time are often in different lines, such as a question and its reply. A clear
    /// change such as "改到禮拜天" counts. Otherwise the user picks among everything that was named.
    init?(_ found: FoundPlan, in transcript: Transcript, today: PlanDay) {
        let spoken = transcript.lines.map {
            SpokenLine($0.text, speaker: $0.speaker, today: today)
        }
        let range = found.lines.clamped(to: 0...max(spoken.count - 1, 0))
        guard !spoken.isEmpty else { return nil }
        let lines = Array(spoken[range])
        let reply = range.upperBound + 1 < spoken.count ? spoken[range.upperBound + 1] : nil
        let changes = PlanChange.all(in: lines, reply: reply, title: found.title)
        let dayChange = changes.last(where: \.movesDay)

        let days = Self.days(in: lines, change: dayChange)
        guard !days.isEmpty else { return nil }
        self.days = days
        day = days.count == 1 ? days[0] : nil
        let isFinal = { (line: SpokenLine) in
            line.days.contains { $0.day.map(days.contains) ?? false }
        }
        let quoted =
            dayChange.map { lines[$0.line] }.flatMap { isFinal($0) ? $0 : nil }
            ?? lines.last(where: isFinal)
        quote = quoted?.text ?? ""
        title = found.title
        // The model may join two places or answer with a time. Keeps only a place someone said.
        let places = [found.place[...]] + found.place.split { "，,、 ".contains($0) }
        place = places.first { place in
            let words = SpokenLine(String(place), speaker: .user, today: today)
            return !place.isEmpty && lines.contains { $0.text.contains(place) }
                && words.days.isEmpty && words.times.isEmpty
        }.map(String.init)
        time = Self.time(in: lines, changes: changes)
    }

    private static func days(in lines: [SpokenLine], change: PlanChange?) -> [PlanDay] {
        func named(after change: PlanChange?) -> [PlanDay] {
            let mentions = lines.enumerated().flatMap { index, line in
                line.days.filter { change?.isBefore($0.range, line: index) ?? true }
            }
            return Set(mentions.compactMap(\.day)).sorted()
        }
        guard let change else { return named(after: nil) }
        let later = named(after: change)
        // Moved to a day that cannot be worked out. The old day is certainly wrong.
        guard let day = change.day else { return later }
        // Another day named afterwards may move it once more.
        return later == [day] ? [day] : named(after: nil)
    }

    private static func time(in lines: [SpokenLine], changes: [PlanChange]) -> PlanTime? {
        var all = lines.enumerated().flatMap { index, line in
            line.times.map { (line: index, time: $0) }
        }
        // "改到禮拜天中午" ends a "晚上七點" agreed before.
        let periodChange = changes.last { $0.period != nil }
        if let periodChange, let period = periodChange.period {
            all.removeAll {
                !periodChange.isBefore($0.time.range, line: $0.line)
                    && $0.time.period.map { $0 != period } ?? false
            }
        }
        if all.contains(where: { !$0.time.isDoubtful }) { all.removeAll(where: \.time.isDoubtful) }

        // Named periods count from the last change that named one.
        func periods(for hour: Int) -> [String] {
            if let period = periodChange?.period { return [period] }
            return lines.flatMap { line in
                line.days.filter { $0.day != nil }.compactMap {
                    line.period(after: $0.range.upperBound, for: hour)
                }
            }
        }

        /// A time without a period takes the one spoken with the day, so "禮拜五晚上" answered by
        /// "好，七點" is 19:00. Unless every period that could apply agrees, both readings stay.
        func readings(of time: SpokenTime, replacing old: [SpokenTime]) -> [ClockTime] {
            var hours = PlanTime.hours(time.hour, period: time.period)
            if time.period == nil {
                let inherited = old.compactMap(\.period)
                let named = periods(for: time.hour) + inherited
                let sameHour = all.map(\.time).filter { $0.hour == time.hour }
                let agreed = Set(
                    (named + sameHour.compactMap(\.period)).map {
                        PlanTime.hours(time.hour, period: $0)
                    })
                let isUsual = inherited.allSatisfy {
                    PlanTime.isUsual(hour: time.hour, period: $0)
                }
                if !named.isEmpty, agreed.count == 1, isUsual { hours = agreed.first! }
            }
            return hours.map { ClockTime(hour: $0, minute: time.minute) }
        }

        if let change = changes.last(where: { $0.time != nil }), let time = change.time {
            let later = all.filter { change.isBefore($0.time.range, line: $0.line) }.map(\.time)
            if later.allSatisfy({ $0.hour == time.hour && $0.minute == time.minute }) {
                let old = all.filter { !change.isBefore($0.time.range, line: $0.line) }.map(\.time)
                // A period may be added when the new time is repeated: "改八點" and "好，晚上八點".
                let last = later.last { $0.period != nil } ?? time
                return PlanTime(readings(of: last, replacing: old))
            }
        }
        // Of the same time spoken twice, the last one is the fuller answer.
        var latest: [ClockTime: SpokenTime] = [:]
        for (_, time) in all {
            latest[ClockTime(hour: time.hour, minute: time.minute)] = time
        }
        return PlanTime(latest.values.flatMap { readings(of: $0, replacing: []) })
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

extension PlanChange {
    /// Whether words in a line come after this change, or are part of it.
    fileprivate func isBefore(_ range: Range<String.Index>, line: Int) -> Bool {
        line > self.line || line == self.line && range.lowerBound > start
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
