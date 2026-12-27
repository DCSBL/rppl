import Foundation
import Testing
@testable import RpplCore

struct ParkReopensAroundTests {
    private let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!

    private func date(_ iso: String, hour: Int = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = amsterdam
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour))!
    }

    /// Open every day in September only, announced to reopen around March 2027.
    private func opening(around: String?) -> ParkOpening {
        ParkOpening(
            rules: [ParkOpeningRule(months: [9], days: ["daily"], open: "10:00", close: "18:00")],
            reopensAround: around
        )
    }

    @Test func nextOpeningNamesTheAnnouncedMonth() {
        let next = ParkSchedule.nextOpening(for: opening(around: "2027-03"), after: date("2026-12-27"), timeZone: amsterdam)
        #expect(next?.isApproximate == true)
        #expect(next?.day == ParkCalendarDay(year: 2027, month: 3, day: 1))
    }

    @Test func withoutAnnouncementTheExactDateStays() {
        let next = ParkSchedule.nextOpening(for: opening(around: nil), after: date("2026-12-27"), timeZone: amsterdam)
        #expect(next?.isApproximate == false)
        #expect(next?.day == ParkCalendarDay(year: 2027, month: 9, day: 1))
    }

    @Test func anExactOpeningBeforeTheAnnouncedMonthWins() {
        let next = ParkSchedule.nextOpening(for: opening(around: "2027-10"), after: date("2026-12-27"), timeZone: amsterdam)
        #expect(next?.isApproximate == false)
        #expect(next?.day == ParkCalendarDay(year: 2027, month: 9, day: 1))
    }

    @Test func dateFilterGuessesOpenFromTheAnnouncedMonthUntilRealHours() {
        let opening = opening(around: "2027-03")
        func day(_ iso: String) -> ParkDaySchedule {
            ParkSchedule.day(for: opening, on: date(iso), timeZone: amsterdam)
        }
        #expect(day("2027-02-15").isExpectedOpen == false)
        #expect(day("2027-03-15").isExpectedOpen)
        #expect(day("2027-03-15").isOpen == false)
        #expect(day("2027-07-01").isExpectedOpen)
        // September has real hours, and after them the guess is over.
        #expect(day("2027-09-10").isOpen)
        #expect(day("2027-09-10").isExpectedOpen == false)
        #expect(day("2027-11-10").isExpectedOpen == false)
    }

    @Test func onceTheMonthHasBegunNoFarExactDateIsShown() {
        let next = ParkSchedule.nextOpening(for: opening(around: "2027-03"), after: date("2027-03-10"), timeZone: amsterdam)
        #expect(next == nil)
    }

    @Test func widgetReadsReopensAround() {
        let state = ParkWidgetState.make(for: opening(around: "2027-03"), at: date("2026-12-27"), timeZone: amsterdam)
        #expect(state == .reopensAround(ParkCalendarDay(year: 2027, month: 3, day: 1)))
    }

    @Test func aBadMonthIsIgnored() {
        let next = ParkSchedule.nextOpening(for: opening(around: "soon"), after: date("2026-12-27"), timeZone: amsterdam)
        #expect(next?.isApproximate == false)
    }

    @Test func yamlFieldFeedsTheOpenDateFilter() throws {
        let park = try ParkCatalog.parse(yaml: """
        version: 1
        id: around
        name: Around
        location: { lat: 52.136, lon: 4.678 }
        opening:
          reopens_around: "2027-03"
          rules:
            - { months: [9], days: [daily], open: "10:00", close: "18:00" }
        """, fallbackId: "x")
        #expect(park.opening?.reopensAround == "2027-03")
        func shown(_ iso: String) -> Bool {
            !ParkListing.filtered([park], favorites: [], filters: ParkFilters(openOnDate: date(iso))).isEmpty
        }
        #expect(shown("2027-02-10") == false)
        #expect(shown("2027-04-10"))
    }
}
