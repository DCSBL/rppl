import Foundation
import Testing
@testable import RpplCore

/// The search for the next opening shares one calendar and one holiday table a year over all its
/// days. These tests hold it to the plain day by day answer.
struct ParkNextOpeningSearchTests {
    private func date(_ iso: String, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }

    /// The first open day after `date`, asked one day at a time.
    private func plainNextDay(for opening: ParkOpening, after date: Date, timeZone: TimeZone) -> ParkCalendarDay? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        for offset in 1...366 {
            let candidate = calendar.date(byAdding: .day, value: offset, to: date)!
            let schedule = ParkSchedule.day(for: opening, on: candidate, timeZone: timeZone)
            guard schedule.isScheduleKnown else { return nil }
            guard schedule.isOpen else { continue }
            guard schedule.windows.first != nil else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: candidate)
            return ParkCalendarDay(year: parts.year!, month: parts.month!, day: parts.day!)
        }
        return nil
    }

    @Test func holidaysOfAYearByDayMatchTheDayLookup() {
        let regions: [(country: String, region: String?)] = [
            ("NL", nil), ("BE", nil), ("GB", nil), ("DE", nil), ("DE", "BY"), ("DE", "nw"), ("DE", "SN"),
        ]
        for (country, region) in regions {
            for year in [2025, 2026, 2027, 2028] {
                let byDay = ParkHolidays.byDay(year: year, country: country, region: region)
                for month in 1...12 {
                    for day in 1...31 {
                        let names = ParkHolidays.names(year: year, month: month, day: day, country: country, region: region)
                        #expect(byDay[month * 100 + day] ?? [] == names, "\(country) \(region ?? "-") \(year)-\(month)-\(day)")
                    }
                }
            }
        }
        #expect(ParkHolidays.byDay(year: 2027, country: nil).isEmpty)
    }

    @Test func everyShippedParkGetsTheSameNextOpeningAsDayByDay() {
        let parks = ParkCatalog.loadBundled()
        #expect(!parks.isEmpty)
        for park in parks {
            // Without the announced month the answer is the exact search alone.
            guard var opening = park.opening else { continue }
            opening.reopensAround = nil
            let zone = park.resolvedTimeZone
            for iso in ["2026-12-27", "2027-03-27", "2027-04-25", "2027-07-15", "2027-10-31"] {
                let from = date(iso, in: zone)
                let next = ParkSchedule.nextOpening(for: opening, after: from, timeZone: zone)
                #expect(next?.day == plainNextDay(for: opening, after: from, timeZone: zone), "\(park.id) after \(iso)")
            }
        }
    }

    @Test func aHolidayRuleIsFoundAcrossTheYearEnd() {
        let zone = TimeZone(identifier: "Europe/Amsterdam")!
        let opening = ParkOpening(rules: [ParkOpeningRule(holidays: ["easter_monday"], open: "10:00", close: "18:00")])
        let next = ParkSchedule.nextOpening(for: opening, after: date("2026-12-27", in: zone), timeZone: zone)
        #expect(next?.day == ParkCalendarDay(year: 2027, month: 3, day: 29))
        #expect(next?.isTomorrow == false)
        let dayBefore = ParkSchedule.nextOpening(for: opening, after: date("2027-03-28", in: zone), timeZone: zone)
        #expect(dayBefore?.isTomorrow == true)
    }

    @Test func aParkThatNeverOpensGivesNoDay() {
        let zone = TimeZone(identifier: "Europe/Berlin")!
        let opening = ParkOpening(rules: [ParkOpeningRule(dates: ["2020-06-01"], open: "10:00", close: "18:00")])
        #expect(ParkSchedule.nextOpening(for: opening, after: date("2026-12-27", in: zone), timeZone: zone) == nil)
    }
}
