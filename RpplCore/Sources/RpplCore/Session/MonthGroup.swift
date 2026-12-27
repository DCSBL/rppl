import Foundation

/// One calendar month of a list that is already in date order, for a section per month.
public struct MonthGroup<Element>: Identifiable {
    /// First moment of the month.
    public let start: Date
    public private(set) var elements: [Element]

    public var id: Date { start }

    /// Keeps the order of `elements`, newest or oldest first.
    public static func groups(_ elements: [Element], calendar: Calendar = .current, date: (Element) -> Date) -> [MonthGroup] {
        elements.reduce(into: []) { groups, element in
            let day = date(element)
            let start = calendar.dateInterval(of: .month, for: day)?.start ?? day
            if groups.last?.start == start {
                groups[groups.count - 1].elements.append(element)
            } else {
                groups.append(MonthGroup(start: start, elements: [element]))
            }
        }
    }
}

extension MonthGroup: Sendable where Element: Sendable {}
