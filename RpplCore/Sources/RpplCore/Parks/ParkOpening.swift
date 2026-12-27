import Foundation

/// Which dates a rule or slot applies to. Every field is optional; missing means "any".
public protocol ParkDateSelector {
    /// 1–12.
    var months: [Int]? { get }
    /// `mon`…`sun`, `weekdays`, `weekend`, `daily`.
    var days: [String]? { get }
    /// Inclusive `yyyy-MM-dd` bounds, e.g. for a seasonal change of hours.
    var from: String? { get }
    var until: String? { get }
    /// Explicit `yyyy-MM-dd` dates (holidays, special days).
    var dates: [String]? { get }
    /// Public holiday names (`easter_sunday`, `christmas_day`, …) or `any`, see `ParkHolidays`.
    var holidays: [String]? { get }
    /// School holiday names (`easter`, `summer`, …) or `any`, see `ParkSchoolHolidays`.
    var schoolHolidays: [String]? { get }
}

public struct ParkOpeningRule: Codable, Equatable, Sendable, ParkDateSelector {
    public var label: String?
    public var months: [Int]?
    public var days: [String]?
    public var from: String?
    public var until: String?
    public var dates: [String]?
    public var holidays: [String]?
    public var schoolHolidays: [String]?
    /// `HH:mm`
    public var open: String
    public var close: String
    public var note: String?

    enum CodingKeys: String, CodingKey {
        case label, months, days, from, until, dates, holidays, open, close, note
        case schoolHolidays = "school_holidays"
    }

    public init(
        label: String? = nil,
        months: [Int]? = nil,
        days: [String]? = nil,
        from: String? = nil,
        until: String? = nil,
        dates: [String]? = nil,
        holidays: [String]? = nil,
        schoolHolidays: [String]? = nil,
        open: String,
        close: String,
        note: String? = nil
    ) {
        self.label = label
        self.months = months
        self.days = days
        self.from = from
        self.until = until
        self.dates = dates
        self.holidays = holidays
        self.schoolHolidays = schoolHolidays
        self.open = open
        self.close = close
        self.note = note
    }
}

/// Fixed-start block. Parks may run blocks only, drop-in windows only, or both.
public struct ParkSlot: Codable, Equatable, Sendable, ParkDateSelector {
    public var id: String
    public var label: String?
    public var months: [Int]?
    public var days: [String]?
    public var from: String?
    public var until: String?
    public var dates: [String]?
    public var holidays: [String]?
    public var schoolHolidays: [String]?
    public var start: String
    public var end: String

    enum CodingKeys: String, CodingKey {
        case id, label, months, days, from, until, dates, holidays, start, end
        case schoolHolidays = "school_holidays"
    }

    public init(
        id: String,
        label: String? = nil,
        months: [Int]? = nil,
        days: [String]? = nil,
        from: String? = nil,
        until: String? = nil,
        dates: [String]? = nil,
        holidays: [String]? = nil,
        schoolHolidays: [String]? = nil,
        start: String,
        end: String
    ) {
        self.id = id
        self.label = label
        self.months = months
        self.days = days
        self.from = from
        self.until = until
        self.dates = dates
        self.holidays = holidays
        self.schoolHolidays = schoolHolidays
        self.start = start
        self.end = end
    }
}

/// Opaque `kind` values for `ParkOpeningException`. Unknown kinds are informational (label and note only).
public enum ParkExceptionKind {
    /// These are the hours on the matching dates; they replace the regular hours.
    public static let hours = "hours"
    /// Closed all day, whatever the regular hours say.
    public static let closed = "closed"
    /// Opens in addition to the regular hours (an extra evening, an early start).
    public static let extra = "extra"
    /// Informational only (competition, party, maintenance); does not change open/closed.
    public static let event = "event"
}

/// A one-off or temporary change on top of the regular `rules`: extra opening hours, a closure
/// for wind or maintenance, an event. Needs at least one of `from`, `until` or `dates`, so a
/// forgotten exception can never apply to every day. Once its dates are past it has no effect.
///
/// Precedence per day: `closed` beats `hours` beats the regular rules; `extra` is added on top of
/// either; `event` and unknown kinds only add a notice.
public struct ParkOpeningException: Codable, Equatable, Sendable, ParkDateSelector {
    /// Opaque, see `ParkExceptionKind`.
    public var kind: String
    public var label: String?
    public var months: [Int]?
    public var days: [String]?
    public var from: String?
    public var until: String?
    public var dates: [String]?
    public var holidays: [String]?
    public var schoolHolidays: [String]?
    /// `HH:mm` or `sunset`. Used by `hours` and `extra`.
    public var open: String?
    public var close: String?
    public var note: String?

    enum CodingKeys: String, CodingKey {
        case kind, label, months, days, from, until, dates, holidays, open, close, note
        case schoolHolidays = "school_holidays"
    }

    public init(
        kind: String,
        label: String? = nil,
        months: [Int]? = nil,
        days: [String]? = nil,
        from: String? = nil,
        until: String? = nil,
        dates: [String]? = nil,
        holidays: [String]? = nil,
        schoolHolidays: [String]? = nil,
        open: String? = nil,
        close: String? = nil,
        note: String? = nil
    ) {
        self.kind = kind
        self.label = label
        self.months = months
        self.days = days
        self.from = from
        self.until = until
        self.dates = dates
        self.holidays = holidays
        self.schoolHolidays = schoolHolidays
        self.open = open
        self.close = close
        self.note = note
    }

    /// `false` for an exception without any date bound; those are ignored.
    var isDateBound: Bool { from != nil || until != nil || dates != nil || holidays != nil || schoolHolidays != nil }

    var normalizedKind: String { kind.lowercased() }
}

public struct ParkOpening: Codable, Equatable, Sendable {
    /// Opaque: `required`, `optional`, `none`.
    /// Page where the park publishes its opening hours.
    public var sourceURL: String?
    public var booking: String?
    public var rules: [ParkOpeningRule]?
    public var slots: [ParkSlot]?
    /// `false` when blocks are plain start times (hourly) rather than numbered ("Block 3"). Default numbered.
    public var numbered: Bool?
    /// Durations a booking can span, in minutes (`[60, 120]` = per 1 or 2 hours).
    public var bookingMinutes: [Int]?
    public var note: String?
    /// Temporary or one-off changes (extra opening hours, closures, events) on top of `rules`.
    public var exceptions: [ParkOpeningException]?
    /// `yyyy-MM`: the park said it reopens "around" that month but has not published hours yet.
    /// Shown as "Reopens around March 2027" instead of a day, and the date filter counts the park as
    /// probably open from that month until real hours say otherwise.
    public var reopensAround: String?
    /// Region code (German state such as `BY`) for holidays that only some states have.
    public var holidayRegion: String?

    /// Whether any `rules` or `slots` are filled in. Without them the park has not told us when it is
    /// open, which reads as unknown, never as closed.
    public var hasSchedule: Bool { !(rules ?? []).isEmpty || !(slots ?? []).isEmpty }

    /// `false` when no rules or slots are filled in: the park has not told us when it is open.
    public var isScheduleKnown: Bool { hasSchedule }

    enum CodingKeys: String, CodingKey {
        case booking, rules, slots, numbered, note, exceptions
        case reopensAround = "reopens_around"
        case holidayRegion = "holiday_region"
        case bookingMinutes = "booking_minutes"
        case sourceURL = "source_url"
    }

    public init(
        sourceURL: String? = nil,
        booking: String? = nil,
        rules: [ParkOpeningRule]? = nil,
        slots: [ParkSlot]? = nil,
        numbered: Bool? = nil,
        bookingMinutes: [Int]? = nil,
        note: String? = nil,
        exceptions: [ParkOpeningException]? = nil,
        reopensAround: String? = nil,
        holidayRegion: String? = nil
    ) {
        self.sourceURL = sourceURL
        self.booking = booking
        self.rules = rules
        self.slots = slots
        self.numbered = numbered
        self.bookingMinutes = bookingMinutes
        self.note = note
        self.exceptions = exceptions
        self.reopensAround = reopensAround
        self.holidayRegion = holidayRegion
    }
}

public struct ParkTimeWindow: Equatable, Sendable {
    public var label: String?
    public var startMinute: Int
    public var endMinute: Int
    public var note: String?
    /// `true` when the window was written as `close: sunset`. `endMinute` is then 00:00 (1440);
    /// show "sunset" instead of a clock time.
    public var endsAtSunset: Bool

    public init(label: String?, startMinute: Int, endMinute: Int, note: String?, endsAtSunset: Bool = false) {
        self.label = label
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.note = note
        self.endsAtSunset = endsAtSunset
    }
}

/// An exception that applies to one day, for showing next to the hours ("Closed: wind").
public struct ParkDayNotice: Equatable, Sendable {
    public var kind: String
    public var label: String?
    public var note: String?

    public init(kind: String, label: String? = nil, note: String? = nil) {
        self.kind = kind
        self.label = label
        self.note = note
    }
}

public struct ParkDaySchedule: Equatable, Sendable {
    public var windows: [ParkTimeWindow]
    /// Slots that fit inside an open window (or are fixed for the day when the park has no drop-in rules).
    public var availableSlots: [ParkSlot]
    /// `false` when the park has no rules or slots filled in, so we can't tell when it is open.
    public var isScheduleKnown: Bool
    /// Exceptions (closures, changed or extra hours, events) that apply to this day.
    public var notices: [ParkDayNotice]
    /// The park has no hours for this day but announced a rough reopening (`reopens_around`) that has
    /// begun, so it is probably open. `isOpen` stays `false`; the date filter still keeps the park.
    public var isExpectedOpen: Bool

    public init(
        windows: [ParkTimeWindow],
        availableSlots: [ParkSlot],
        isScheduleKnown: Bool = true,
        notices: [ParkDayNotice] = [],
        isExpectedOpen: Bool = false
    ) {
        self.windows = windows
        self.availableSlots = availableSlots
        self.isScheduleKnown = isScheduleKnown
        self.notices = notices
        self.isExpectedOpen = isExpectedOpen
    }

    /// Closed all day by a `closed` exception (unplanned closure), not just by the regular hours.
    public var isClosedByException: Bool {
        notices.contains { $0.kind.lowercased() == ParkExceptionKind.closed }
    }

    public var isOpen: Bool { isScheduleKnown && (!windows.isEmpty || !availableSlots.isEmpty) }
}

public struct ParkScheduleLine: Equatable, Sendable {
    public var label: String?
    public var days: [String]?
    public var from: String?
    public var until: String?
    public var dates: [String]?
    public var holidays: [String]?
    public var schoolHolidays: [String]?
    public var open: String
    public var close: String
    public var note: String?
}

/// One display entry per month; `lines` holds the specialities (weekend hours, beginner hour, …).
/// `month == nil` collects rules without a `months` selector.
public struct ParkMonthSchedule: Equatable, Sendable, Identifiable {
    public var month: Int?
    public var lines: [ParkScheduleLine]

    public var id: Int { month ?? 0 }
}

/// Whether a park is open right now, accounting for the current time — not just whether today
/// has any opening windows at all.
public enum ParkOpenStatus: Equatable, Sendable {
    /// Open now, or opens later today.
    case openToday
    case opensTomorrow
    /// Not open today, and the next opening isn't tomorrow either (or there's no schedule at all).
    case closed
    /// The park only publishes fixed block times with no confirmed weekly day pattern, so open/closed
    /// can't be determined for any given day.
    case unknown
}

/// `status(for:at:timeZone:)` plus the window that status is actually about, so callers can show
/// "open until 20:00" / "opens 15:00–20:00" instead of just a category.
public struct ParkOpenStatusDetail: Equatable, Sendable {
    public var status: ParkOpenStatus
    /// Set only when `status == .openToday`: the window covering now, or (if none has started yet)
    /// the next one opening today.
    public var window: ParkTimeWindow?
    /// Set only alongside `window`: `true` when `window` has already started (now falls inside it),
    /// `false` when it opens later today.
    public var windowHasStarted: Bool?

    public init(status: ParkOpenStatus, window: ParkTimeWindow? = nil, windowHasStarted: Bool? = nil) {
        self.status = status
        self.window = window
        self.windowHasStarted = windowHasStarted
    }
}

/// The first window of the next day the park is open, as real instants in the park's time zone.
public struct ParkNextOpening: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var isTomorrow: Bool
    /// The calendar day of `start` in the park's time zone, ready to show without the zone.
    public var day: ParkCalendarDay
    /// `true` when only a month is known (`reopens_around`): `day` is the first of that month and the
    /// UI names the month, not the day.
    public var isApproximate: Bool = false
}

/// A calendar day without a time zone, so "1 April 2027" reads the same wherever the rider is.
public struct ParkCalendarDay: Equatable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// "March 2027", for a reopening that only names a month.
    public var monthText: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)) else { return "" }
        return date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.wide).year())
    }

    /// "1 Apr 2027", in the device's date order.
    public var displayText: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return "" }
        return date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).day().month(.abbreviated).year())
    }
}

/// One exception on one concrete day, for an "upcoming changes" list.
public struct ParkExceptionOccurrence: Equatable, Sendable, Identifiable {
    /// `yyyy-MM-dd` in the park's time zone.
    public var date: String
    public var kind: String
    public var label: String?
    public var note: String?
    /// Resolved windows (`sunset` already turned into minutes); empty for `closed` and `event`.
    public var windows: [ParkTimeWindow]

    public var id: String { "\(date)|\(kind)|\(label ?? "")|\(windows.first?.startMinute ?? -1)" }
}

/// Consecutive days with the same exception, shown as one period ("1 Jan – 28 Feb").
public struct ParkExceptionPeriod: Equatable, Sendable, Identifiable {
    /// `yyyy-MM-dd`, first and last day (equal for a single day).
    public var from: String
    public var until: String
    public var kind: String
    public var label: String?
    public var note: String?
    public var windows: [ParkTimeWindow]

    public var id: String { "\(from)|\(until)|\(kind)|\(label ?? "")|\(windows.first?.startMinute ?? -1)" }
    public var isSingleDay: Bool { from == until }

    /// Merges day-by-day occurrences (oldest first) that follow each other with identical content.
    public static func grouping(_ occurrences: [ParkExceptionOccurrence]) -> [ParkExceptionPeriod] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        func dayAfter(_ iso: String) -> String? {
            let parts = iso.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
                  let next = calendar.date(byAdding: .day, value: 1, to: date)
            else { return nil }
            let c = calendar.dateComponents([.year, .month, .day], from: next)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        var result: [ParkExceptionPeriod] = []
        for occurrence in occurrences {
            if let index = result.lastIndex(where: {
                $0.kind == occurrence.kind && $0.label == occurrence.label && $0.note == occurrence.note
                    && $0.windows == occurrence.windows && dayAfter($0.until) == occurrence.date
            }) {
                result[index].until = occurrence.date
            } else {
                result.append(ParkExceptionPeriod(
                    from: occurrence.date, until: occurrence.date, kind: occurrence.kind,
                    label: occurrence.label, note: occurrence.note, windows: occurrence.windows
                ))
            }
        }
        return result.sorted { $0.from < $1.from }
    }
}

public enum ParkSchedule {
    /// Collapses opening rules into one entry per month, ordered January to December.
    public static func months(for opening: ParkOpening?) -> [ParkMonthSchedule] {
        var byMonth: [Int?: [ParkScheduleLine]] = [:]
        for rule in opening?.rules ?? [] {
            let line = ParkScheduleLine(
                label: rule.label,
                days: rule.days,
                from: rule.from,
                until: rule.until,
                dates: rule.dates,
                holidays: rule.holidays,
                schoolHolidays: rule.schoolHolidays,
                open: rule.open,
                close: rule.close,
                note: rule.note
            )
            let dateMonths = Set((rule.dates ?? []).compactMap { Int($0.split(separator: "-").dropFirst().first ?? "") })
            let keys: [Int?] = rule.months.map { $0.map { Optional($0) } }
                ?? (dateMonths.isEmpty ? [nil] : dateMonths.sorted().map { Optional($0) })
            for month in keys {
                byMonth[month, default: []].append(line)
            }
        }
        return byMonth
            .map { ParkMonthSchedule(month: $0.key, lines: $0.value) }
            .sorted { ($0.month ?? 13) < ($1.month ?? 13) }
    }

    public static func day(
        for opening: ParkOpening?,
        on date: Date,
        timeZone: TimeZone
    ) -> ParkDaySchedule {
        var result = exactDay(for: opening, on: date, timeZone: timeZone)
        if result.isScheduleKnown, !result.isOpen, !result.isClosedByException,
           isExpectedOpen(for: opening, on: date, timeZone: timeZone) {
            result.isExpectedOpen = true
        }
        return result
    }

    /// First day (00:00 in the park's zone) of the month in `reopens_around`, if it parses.
    static func reopeningStart(for opening: ParkOpening?, timeZone: TimeZone) -> Date? {
        guard let text = opening?.reopensAround else { return nil }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    }

    /// `date` is in or after the announced reopening month and no exact opening day has come since.
    static func isExpectedOpen(for opening: ParkOpening?, on date: Date, timeZone: TimeZone) -> Bool {
        guard let start = reopeningStart(for: opening, timeZone: timeZone), date >= start else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let target = calendar.startOfDay(for: date)
        guard let span = calendar.dateComponents([.day], from: start, to: target).day, span <= 366 else { return false }
        var days = Days(timeZone: timeZone, holidayRegion: opening?.holidayRegion)
        var cursor = start
        while cursor < target {
            if exactDay(for: opening, on: cursor, days: &days).isOpen { return false }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { return false }
            cursor = next
        }
        return true
    }

    private static func exactDay(
        for opening: ParkOpening?,
        on date: Date,
        timeZone: TimeZone
    ) -> ParkDaySchedule {
        var days = Days(timeZone: timeZone, holidayRegion: opening?.holidayRegion)
        return exactDay(for: opening, on: date, days: &days)
    }

    /// The day's schedule from the hours alone, without `reopens_around`. A search over many days
    /// passes the same `days` each time, so the calendar and the holiday tables are made once.
    private static func exactDay(
        for opening: ParkOpening?,
        on date: Date,
        days: inout Days
    ) -> ParkDaySchedule {
        // No opening times filled in at all is "unknown", not "closed": nobody told us either way.
        let unknown = ParkDaySchedule(windows: [], availableSlots: [], isScheduleKnown: false)
        guard let opening else { return unknown }
        guard let context = days.context(for: date) else {
            return ParkDaySchedule(windows: [], availableSlots: [], isScheduleKnown: true)
        }

        let active = activeExceptions(in: opening, on: context)
        let notices = active.map { ParkDayNotice(kind: $0.normalizedKind, label: $0.label, note: $0.note) }

        // An empty weekly pattern stays unknown, unless an exception states what happens that day.
        let noPattern = !opening.hasSchedule
        if noPattern, !active.contains(where: { [ParkExceptionKind.hours, ParkExceptionKind.closed].contains($0.normalizedKind) }) {
            return ParkDaySchedule(windows: [], availableSlots: [], isScheduleKnown: false, notices: notices)
        }

        if active.contains(where: { $0.normalizedKind == ParkExceptionKind.closed }) {
            return ParkDaySchedule(windows: [], availableSlots: [], isScheduleKnown: true, notices: notices)
        }

        let rules: [ParkOpeningRule] = opening.rules ?? []
        // Rules that name a public holiday replace the ordinary rules on that day, then those that
        // name a school holiday.
        let matching = rules.filter { context.matches($0) }
        let holidayRules = matching.filter { $0.holidays != nil }
        let schoolRules = matching.filter { $0.schoolHolidays != nil }
        let chosenRules = !holidayRules.isEmpty ? holidayRules : (!schoolRules.isEmpty ? schoolRules : matching)
        let regular: [ParkTimeWindow] = chosenRules.compactMap { rule in
            makeWindow(open: rule.open, close: rule.close, label: rule.label, note: rule.note)
        }
        let replacing = windows(of: active, kind: ParkExceptionKind.hours)
        let extra = windows(of: active, kind: ParkExceptionKind.extra)
        let windows = ((replacing.isEmpty ? regular : replacing) + extra).sorted { $0.startMinute < $1.startMinute }

        let matchingSlots = (opening.slots ?? []).filter { context.matches($0) }
        let holidaySlots = matchingSlots.filter { $0.holidays != nil }
        let schoolSlots = matchingSlots.filter { $0.schoolHolidays != nil }
        let slots = !holidaySlots.isEmpty ? holidaySlots : (!schoolSlots.isEmpty ? schoolSlots : matchingSlots)
        let available: [ParkSlot]
        if rules.isEmpty, replacing.isEmpty, extra.isEmpty {
            available = slots
        } else {
            available = slots.filter { slot in
                guard let start = minutes(slot.start), var end = minutes(slot.end) else { return false }
                if end <= start { end += 24 * 60 }
                return windows.contains { start >= $0.startMinute && end <= $0.endMinute }
            }
        }
        return ParkDaySchedule(windows: windows, availableSlots: available, notices: notices)
    }

    /// Every exception on each of the next `days` days starting at `date`, oldest first. Past
    /// exceptions never show up, so old entries can stay in the file until someone tidies them.
    public static func upcomingExceptions(
        for opening: ParkOpening?,
        from date: Date,
        days horizon: Int = 90,
        timeZone: TimeZone
    ) -> [ParkExceptionOccurrence] {
        guard let opening, !(opening.exceptions ?? []).isEmpty, horizon > 0 else { return [] }
        var days = Days(timeZone: timeZone, holidayRegion: opening.holidayRegion)
        let calendar = days.calendar
        var result: [ParkExceptionOccurrence] = []
        for offset in 0..<horizon {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date),
                  let context = days.context(for: day)
            else { continue }
            for exception in activeExceptions(in: opening, on: context) {
                let kind = exception.normalizedKind
                let resolved: [ParkTimeWindow]
                if kind == ParkExceptionKind.hours || kind == ParkExceptionKind.extra {
                    resolved = windows(of: [exception], kind: kind)
                } else {
                    resolved = []
                }
                result.append(ParkExceptionOccurrence(
                    date: context.isoDate,
                    kind: kind,
                    label: exception.label,
                    note: exception.note,
                    windows: resolved
                ))
            }
        }
        return result
    }

    /// Today's `isOpen` alone doesn't account for the current time of day — a park that closed
    /// at 18:00 still has windows "today" at 20:00. This checks whether now still falls inside
    /// (or before) one of today's windows before falling back to tomorrow's schedule.
    public static func status(
        for opening: ParkOpening?,
        at date: Date,
        timeZone: TimeZone
    ) -> ParkOpenStatus {
        statusDetail(for: opening, at: date, timeZone: timeZone).status
    }

    /// Same as `status(for:at:timeZone:)`, plus the window that status is about (for `.openToday`).
    public static func statusDetail(
        for opening: ParkOpening?,
        at date: Date,
        timeZone: TimeZone
    ) -> ParkOpenStatusDetail {
        guard let opening else { return ParkOpenStatusDetail(status: .unknown) }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let nowMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)

        let today = day(for: opening, on: date, timeZone: timeZone)
        guard today.isScheduleKnown else { return ParkOpenStatusDetail(status: .unknown) }
        if let window = today.windows.first(where: { nowMinute < $0.endMinute }) {
            return ParkOpenStatusDetail(status: .openToday, window: window, windowHasStarted: nowMinute >= window.startMinute)
        }

        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else {
            return ParkOpenStatusDetail(status: .closed)
        }
        let tomorrowDay = day(for: opening, on: tomorrow, timeZone: timeZone)
        guard tomorrowDay.isScheduleKnown else { return ParkOpenStatusDetail(status: .unknown) }
        return ParkOpenStatusDetail(status: tomorrowDay.isOpen ? .opensTomorrow : .closed)
    }

    /// The next day after `date` with an opening window, or nil when that can't be said for certain:
    /// an unknown day comes first, the park only has fixed slots (no window start), or it stays
    /// closed for the whole `horizon`.
    public static func nextOpening(
        for opening: ParkOpening?,
        after date: Date,
        timeZone: TimeZone,
        horizon: Int = 366
    ) -> ParkNextOpening? {
        let exact = exactNextOpening(for: opening, after: date, timeZone: timeZone, horizon: horizon)
        guard let around = reopeningStart(for: opening, timeZone: timeZone) else { return exact }
        if around > date {
            // An announced month that comes before the first exact opening wins ("Reopens around March").
            let exactIsLater = exact.map { $0.start > around } ?? true
            if exactIsLater {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = timeZone
                let parts = calendar.dateComponents([.year, .month], from: around)
                guard let year = parts.year, let month = parts.month else { return exact }
                return ParkNextOpening(
                    start: around,
                    end: around,
                    isTomorrow: false,
                    day: ParkCalendarDay(year: year, month: month, day: 1),
                    isApproximate: true
                )
            }
            return exact
        }
        // The announced month has begun and no hours came: do not point at a far later exact opening.
        if isExpectedOpen(for: opening, on: date, timeZone: timeZone) { return nil }
        return exact
    }

    private static func exactNextOpening(
        for opening: ParkOpening?,
        after date: Date,
        timeZone: TimeZone,
        horizon: Int
    ) -> ParkNextOpening? {
        guard horizon >= 1 else { return nil }
        var days = Days(timeZone: timeZone, holidayRegion: opening?.holidayRegion)
        let calendar = days.calendar
        for offset in 1...horizon {
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: date) else { return nil }
            // Only the hours count here. `day(for:on:timeZone:)` would also work out "probably open"
            // for every closed day, a search of its own that this one never reads.
            let schedule = exactDay(for: opening, on: candidate, days: &days)
            guard schedule.isScheduleKnown else { return nil }
            guard schedule.isOpen else { continue }
            guard let window = schedule.windows.first else { return nil }
            let midnight = calendar.startOfDay(for: candidate)
            guard let start = calendar.date(byAdding: .minute, value: window.startMinute, to: midnight),
                  let end = calendar.date(byAdding: .minute, value: window.endMinute, to: midnight)
            else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: candidate)
            guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else { return nil }
            return ParkNextOpening(
                start: start,
                end: end,
                isTomorrow: offset == 1,
                day: ParkCalendarDay(year: year, month: month, day: dayOfMonth)
            )
        }
        return nil
    }

    public static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        return hour * 60 + minute
    }

    public static func timeText(minutes: Int) -> String {
        let wrapped = minutes % (24 * 60)
        return String(format: "%02d:%02d", wrapped / 60, wrapped % 60)
    }

    /// A minute of the day as the reader's clock shows it (`18:00`, `6:00 PM`). Formatted in UTC so a
    /// daylight saving day can never shift it. `timeText` stays the stored `HH:mm`.
    public static func displayTime(minutes: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let wrapped = ((minutes % 1440) + 1440) % 1440
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: utc)
        return Date(timeIntervalSinceReferenceDate: TimeInterval(wrapped * 60)).formatted(style)
    }

    /// Makes the `DayContext` of each day of one park. It keeps the calendar and the public holidays
    /// of a year, so a search over many days does not build them again for every day.
    private struct Days {
        let calendar: Calendar
        private let country: String?
        private let region: String?
        private var holidays: [Int: [Int: Set<String>]] = [:]

        init(timeZone: TimeZone, holidayRegion: String?) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            self.calendar = calendar
            self.country = ParkHolidays.country(for: timeZone)
            self.region = holidayRegion
        }

        mutating func context(for date: Date) -> DayContext? {
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
            guard let year = parts.year, let month = parts.month,
                  let day = parts.day, let weekday = parts.weekday
            else { return nil }
            let ofYear: [Int: Set<String>]
            if let known = holidays[year] {
                ofYear = known
            } else {
                ofYear = ParkHolidays.byDay(year: year, country: country, region: region)
                holidays[year] = ofYear
            }
            let isoDate = String(format: "%04d-%02d-%02d", year, month, day)
            return DayContext(
                isoDate: isoDate,
                month: month,
                weekday: weekday,
                holidayNames: ofYear[month * 100 + day] ?? [],
                schoolHolidayNames: ParkSchoolHolidays.names(isoDate: isoDate, country: country, region: region)
            )
        }
    }

    /// A calendar day in the park's time zone, with the selector matching rules and slots share.
    private struct DayContext {
        let isoDate: String
        let month: Int
        /// Gregorian, 1 = Sunday.
        let weekday: Int
        /// Public holidays on this day (`ParkHolidays` tokens).
        let holidayNames: Set<String>
        /// School holidays on this day (`ParkSchoolHolidays` tokens).
        let schoolHolidayNames: Set<String>

        func matches(_ selector: some ParkDateSelector) -> Bool {
            if let months = selector.months, !months.contains(month) { return false }
            if let days = selector.days, !days.contains(where: { ParkSchedule.dayToken($0, matches: weekday) }) { return false }
            if let from = selector.from, isoDate < from { return false }
            if let until = selector.until, isoDate > until { return false }
            if let dates = selector.dates, !dates.contains(isoDate) { return false }
            if let holidays = selector.holidays {
                let wanted = Set(holidays.map { $0.lowercased() })
                let hit = wanted.contains(ParkHolidays.any) ? !holidayNames.isEmpty : !wanted.isDisjoint(with: holidayNames)
                if !hit { return false }
            }
            if let school = selector.schoolHolidays {
                let wanted = Set(school.map { $0.lowercased() })
                let hit = wanted.contains(ParkSchoolHolidays.any) ? !schoolHolidayNames.isEmpty : !wanted.isDisjoint(with: schoolHolidayNames)
                if !hit { return false }
            }
            return true
        }
    }

    private static func activeExceptions(in opening: ParkOpening, on context: DayContext) -> [ParkOpeningException] {
        (opening.exceptions ?? []).filter { $0.isDateBound && context.matches($0) }
    }

    private static func windows(of exceptions: [ParkOpeningException], kind: String) -> [ParkTimeWindow] {
        exceptions.filter { $0.normalizedKind == kind }.compactMap { exception in
            guard let open = exception.open, let close = exception.close else { return nil }
            return makeWindow(open: open, close: close, label: exception.label, note: exception.note)
        }
    }

    /// `HH:mm` or `sunset`. `sunset` is not calculated: it is a label for "until the end of the day",
    /// so the park counts as closed from 00:00.
    private static func resolveTime(_ text: String) -> (minute: Int, isSolar: Bool)? {
        if text.lowercased() == "sunset" { return (24 * 60, true) }
        return minutes(text).map { ($0, false) }
    }

    /// A window that ends at or before its start wraps past midnight, except when it involves
    /// `sunset` (00:00): that never wraps into the next day.
    private static func makeWindow(open: String, close: String, label: String?, note: String?) -> ParkTimeWindow? {
        guard let start = resolveTime(open), let endTime = resolveTime(close) else { return nil }
        var end = endTime.minute
        if end <= start.minute {
            if start.isSolar || endTime.isSolar { return nil }
            end += 24 * 60
        }
        return ParkTimeWindow(label: label, startMinute: start.minute, endMinute: end, note: note, endsAtSunset: endTime.isSolar)
    }

    /// `weekday`: Gregorian, 1 = Sunday.
    private static func dayToken(_ token: String, matches weekday: Int) -> Bool {
        switch token.lowercased() {
        case "daily", "all": return true
        case "weekdays": return (2...6).contains(weekday)
        case "weekend": return weekday == 1 || weekday == 7
        case "sun": return weekday == 1
        case "mon": return weekday == 2
        case "tue": return weekday == 3
        case "wed": return weekday == 4
        case "thu": return weekday == 5
        case "fri": return weekday == 6
        case "sat": return weekday == 7
        default: return false
        }
    }
}
