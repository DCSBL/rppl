import Foundation
import Testing
@testable import RpplCore

struct MonthGroupTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @Test func splitsPerMonthAndKeepsOrder() {
        let days = [day(2026, 10, 31), day(2026, 10, 4), day(2026, 9, 30), day(2025, 9, 1)]
        let groups = MonthGroup.groups(days, calendar: calendar) { $0 }
        #expect(groups.map(\.elements) == [[days[0], days[1]], [days[2]], [days[3]]])
        #expect(groups.first?.start == calendar.date(from: DateComponents(year: 2026, month: 10)))
    }

    @Test func emptyListHasNoMonths() {
        #expect(MonthGroup.groups([Date](), calendar: calendar) { $0 }.isEmpty)
    }
}
