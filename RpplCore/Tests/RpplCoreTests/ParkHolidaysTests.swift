import Foundation
import Testing
@testable import RpplCore

struct ParkHolidaysTests {
    private let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
    private let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func noon(_ iso: String, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }

    @Test func easterDates() {
        #expect(ParkHolidays.easter(year: 2026) == (4, 5))
        #expect(ParkHolidays.easter(year: 2027) == (3, 28))
        #expect(ParkHolidays.easter(year: 2028) == (4, 16))
    }

    @Test func dutchHolidays2027() {
        func names(_ m: Int, _ d: Int) -> Set<String> { ParkHolidays.names(year: 2027, month: m, day: d, country: "NL") }
        #expect(names(3, 28).contains("easter_sunday"))
        #expect(names(3, 29).contains("easter_monday"))
        #expect(names(5, 6).contains("ascension"))
        #expect(names(5, 16).contains("pentecost_sunday"))
        #expect(names(5, 17).contains("pentecost_monday"))
        // 27 April 2027 is a Tuesday.
        #expect(names(4, 27).contains("kings_day"))
        // 27 April 2025 is a Sunday, so King's Day is on the 26th.
        #expect(ParkHolidays.names(year: 2025, month: 4, day: 26, country: "NL").contains("kings_day"))
        #expect(names(6, 1).isEmpty)
    }

    @Test func germanRegionalHolidaysNeedTheRegion() {
        #expect(ParkHolidays.names(year: 2027, month: 1, day: 6, country: "DE").isEmpty)
        #expect(ParkHolidays.names(year: 2027, month: 1, day: 6, country: "DE", region: "BY").contains("epiphany"))
        #expect(ParkHolidays.names(year: 2027, month: 5, day: 27, country: "DE", region: "NW").contains("corpus_christi"))
        #expect(ParkHolidays.names(year: 2027, month: 11, day: 17, country: "DE", region: "SN").contains("repentance_day"))
    }

    @Test func britishBankHolidaysMoveOffTheWeekend() {
        // Christmas Day 2027 is a Saturday, Boxing Day a Sunday.
        #expect(ParkHolidays.names(year: 2027, month: 12, day: 27, country: "GB").contains("christmas_day"))
        #expect(ParkHolidays.names(year: 2027, month: 12, day: 28, country: "GB").contains("boxing_day"))
        #expect(ParkHolidays.names(year: 2027, month: 5, day: 31, country: "GB").contains("spring_bank_holiday"))
    }

    @Test func holidayRuleReplacesOrdinaryHoursOnThatDay() {
        let opening = ParkOpening(rules: [
            ParkOpeningRule(months: [3, 4], days: ["weekdays"], open: "14:00", close: "20:00"),
            ParkOpeningRule(months: [3, 4], days: ["weekend"], open: "12:00", close: "18:00"),
            ParkOpeningRule(months: [3, 4], holidays: ["easter_monday"], open: "12:00", close: "17:00"),
        ])
        // Easter Monday 2027-03-29: holiday hours only, not the weekday rule.
        let monday = ParkSchedule.day(for: opening, on: noon("2027-03-29", in: amsterdam), timeZone: amsterdam)
        #expect(monday.windows.count == 1)
        #expect(monday.windows.first?.startMinute == 12 * 60)
        #expect(monday.windows.first?.endMinute == 17 * 60)
        // The next Monday is an ordinary weekday again.
        let next = ParkSchedule.day(for: opening, on: noon("2027-04-05", in: amsterdam), timeZone: amsterdam)
        #expect(next.windows.first?.startMinute == 14 * 60)
    }

    @Test func anyMatchesEveryHolidayAndExceptionsCanUseHolidays() {
        let opening = ParkOpening(
            rules: [ParkOpeningRule(months: [12], open: "10:00", close: "18:00")],
            exceptions: [ParkOpeningException(kind: "closed", holidays: ["christmas_day", "boxing_day"])]
        )
        let christmas = ParkSchedule.day(for: opening, on: noon("2027-12-25", in: berlin), timeZone: berlin)
        #expect(!christmas.isOpen)
        let ordinary = ParkSchedule.day(for: opening, on: noon("2027-12-23", in: berlin), timeZone: berlin)
        #expect(ordinary.isOpen)
        let anyRule = ParkOpening(rules: [
            ParkOpeningRule(open: "10:00", close: "18:00"),
            ParkOpeningRule(holidays: ["any"], open: "12:00", close: "16:00"),
        ])
        let newYear = ParkSchedule.day(for: anyRule, on: noon("2027-01-01", in: berlin), timeZone: berlin)
        #expect(newYear.windows.first?.startMinute == 12 * 60)
    }

    @Test func project7UsesWeekendHoursOnAscension() throws {
        let park = try #require(ParkCatalog.loadBundled().first { $0.id == "project7-rotterdam" })
        let day = ParkSchedule.day(for: park.opening, on: noon("2027-05-06", in: amsterdam), timeZone: amsterdam)
        #expect(day.windows.first?.startMinute == 12 * 60 + 30)
        #expect(day.windows.first?.endMinute == 20 * 60)
    }
}

struct ParkSchoolHolidaysTests {
    private let brussels = TimeZone(identifier: "Europe/Brussels")!
    private let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!

    private func noon(_ iso: String, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))!
    }

    @Test func dutchRegionsDiffer() {
        #expect(ParkSchoolHolidays.names(isoDate: "2027-02-14", country: "NL", region: "south") == ["spring"])
        #expect(ParkSchoolHolidays.names(isoDate: "2027-02-14", country: "NL", region: "north").isEmpty)
        // Without a region only holidays equal in all regions count.
        #expect(ParkSchoolHolidays.names(isoDate: "2027-02-14", country: "NL", region: nil).isEmpty)
        #expect(ParkSchoolHolidays.names(isoDate: "2027-04-30", country: "NL", region: nil) == ["may"])
    }

    @Test func flandersNeedsItsRegion() {
        #expect(ParkSchoolHolidays.names(isoDate: "2027-04-01", country: "BE", region: "VLG") == ["easter"])
        #expect(ParkSchoolHolidays.names(isoDate: "2027-04-01", country: "BE", region: nil).isEmpty)
        #expect(ParkSchoolHolidays.names(isoDate: "2027-04-12", country: "BE", region: "VLG").isEmpty)
    }

    @Test func schoolRuleReplacesOrdinaryHoursButPublicHolidayWins() {
        let opening = ParkOpening(
            rules: [
                ParkOpeningRule(months: [3, 4], days: ["daily"], open: "16:00", close: "19:00"),
                ParkOpeningRule(schoolHolidays: ["easter"], open: "15:00", close: "19:00"),
                ParkOpeningRule(holidays: ["easter_monday"], open: "13:00", close: "19:00"),
            ],
            holidayRegion: "VLG"
        )
        // Tuesday 30 March 2027: school holiday hours.
        let tuesday = ParkSchedule.day(for: opening, on: noon("2027-03-30", in: brussels), timeZone: brussels)
        #expect(tuesday.windows.first?.startMinute == 15 * 60)
        // Easter Monday 29 March 2027: the public holiday rule wins.
        let monday = ParkSchedule.day(for: opening, on: noon("2027-03-29", in: brussels), timeZone: brussels)
        #expect(monday.windows.first?.startMinute == 13 * 60)
        // After the holiday the ordinary hours return.
        let later = ParkSchedule.day(for: opening, on: noon("2027-04-13", in: brussels), timeZone: brussels)
        #expect(later.windows.first?.startMinute == 16 * 60)
    }

    @Test func outsiderUsesPaasvakantieHours() throws {
        let park = try #require(ParkCatalog.loadBundled().first { $0.id == "outsider-oudenaarde" })
        let saturday = ParkSchedule.day(for: park.opening, on: noon("2027-04-03", in: brussels), timeZone: brussels)
        #expect(saturday.windows.first?.startMinute == 13 * 60)
        let tuesday = ParkSchedule.day(for: park.opening, on: noon("2027-04-06", in: brussels), timeZone: brussels)
        #expect(tuesday.windows.first?.startMinute == 15 * 60)
        // The cable is closed on the Monday after the holiday and in November.
        #expect(!ParkSchedule.day(for: park.opening, on: noon("2027-04-12", in: brussels), timeZone: brussels).isOpen)
        #expect(!ParkSchedule.day(for: park.opening, on: noon("2027-11-02", in: brussels), timeZone: brussels).isOpen)
    }

    @Test func parkFilesNameSchoolHolidays() throws {
        let yaml = """
        version: 1
        id: test
        name: Test
        location:
          lat: 52
          lon: 5
        opening:
          rules:
            - school_holidays: [easter]
              open: "15:00"
              close: "19:00"
          slots:
            - id: a
              school_holidays: [may]
              start: "15:00"
              end: "16:00"
          exceptions:
            - kind: closed
              school_holidays: [summer]
        """
        let park = try ParkCatalog.parse(yaml: yaml, fallbackId: "test"), opening = try #require(park.opening)
        #expect(opening.rules?.first?.schoolHolidays == ["easter"])
        #expect(opening.slots?.first?.schoolHolidays == ["may"])
        #expect(opening.exceptions?.first?.schoolHolidays == ["summer"])
        #expect(try ParkCatalog.encode(park).contains("school_holidays"))
    }

    /// App versions up to 2026.12.2 skip the holiday selectors: without dates such a rule applies to every day there.
    @Test func holidayRulesOfParksHaveDatesForOlderApps() {
        for park in ParkCatalog.loadBundled() {
            for rule in park.opening?.rules ?? [] where rule.holidays != nil || rule.schoolHolidays != nil {
                #expect(rule.dates != nil || (rule.from != nil && rule.until != nil), "\(park.id)")
            }
        }
    }
}

struct ParkExceptionPeriodTests {
    private func occurrence(_ date: String, kind: String = "closed", label: String? = "Winter break") -> ParkExceptionOccurrence {
        ParkExceptionOccurrence(date: date, kind: kind, label: label, note: nil, windows: [])
    }

    @Test func consecutiveDaysBecomeOnePeriod() {
        let periods = ParkExceptionPeriod.grouping([
            occurrence("2027-02-27"), occurrence("2027-02-28"), occurrence("2027-03-01"),
            occurrence("2027-03-05"),
        ])
        #expect(periods.map(\.from) == ["2027-02-27", "2027-03-05"])
        #expect(periods.first?.until == "2027-03-01")
        #expect(periods.last?.isSingleDay == true)
    }

    @Test func differentContentStaysApart() {
        let periods = ParkExceptionPeriod.grouping([
            occurrence("2027-01-01"), occurrence("2027-01-02", label: "Other"),
        ])
        #expect(periods.count == 2)
    }
}
