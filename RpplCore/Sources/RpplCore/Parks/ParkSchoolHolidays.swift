import Foundation

/// School holidays per country and region, from the official calendars. Dates are dated tables, so
/// a school year needs adding once a year; a day outside the tables simply has no school holiday.
///
/// A rule, slot or exception names them with `school_holidays:` (`autumn`, `christmas`, `spring`,
/// `easter`, `may`, `summer`, or `any`). The region comes from `opening.holiday_region`.
///
/// Sources (read 2026-12-27):
/// - NL, advised dates of the ministry: rijksoverheid.nl "Overzicht schoolvakanties 2026-2027".
///   Regions `north`, `middle`, `south`. Without a region only the holidays that are the same in
///   all three count (christmas, may).
/// - BE, Flanders: Katholiek Onderwijs Vlaanderen "schoolkalender" 2026-2027. Needs region `VLG`;
///   the French and German speaking communities differ and are not in the tables yet.
public enum ParkSchoolHolidays {
    public static let any = "any"

    struct Period {
        var name: String
        var from: String
        var until: String
        /// `nil`: the same in every region of the country.
        var region: String?
    }

    private static let netherlands: [Period] = [
        Period(name: "autumn", from: "2026-10-10", until: "2026-10-18", region: "north"),
        Period(name: "autumn", from: "2026-10-17", until: "2026-10-25", region: "middle"),
        Period(name: "autumn", from: "2026-10-17", until: "2026-10-25", region: "south"),
        Period(name: "christmas", from: "2026-12-19", until: "2027-01-03", region: nil),
        Period(name: "spring", from: "2027-02-20", until: "2027-02-28", region: "north"),
        Period(name: "spring", from: "2027-02-20", until: "2027-02-28", region: "middle"),
        Period(name: "spring", from: "2027-02-13", until: "2027-02-21", region: "south"),
        Period(name: "may", from: "2027-04-24", until: "2027-05-02", region: nil),
        Period(name: "summer", from: "2027-07-10", until: "2027-08-22", region: "north"),
        Period(name: "summer", from: "2027-07-17", until: "2027-08-29", region: "middle"),
        Period(name: "summer", from: "2027-07-24", until: "2027-09-05", region: "south"),
    ]

    private static let flanders: [Period] = [
        Period(name: "autumn", from: "2026-11-02", until: "2026-11-08", region: nil),
        Period(name: "christmas", from: "2026-12-21", until: "2027-01-03", region: nil),
        // Krokusvakantie.
        Period(name: "spring", from: "2027-02-08", until: "2027-02-14", region: nil),
        Period(name: "easter", from: "2027-03-29", until: "2027-04-11", region: nil),
        Period(name: "summer", from: "2027-07-01", until: "2027-08-31", region: nil),
    ]

    private static func periods(country: String?, region: String?) -> [Period] {
        let region = region?.lowercased()
        switch country {
        case "NL":
            return netherlands.filter { $0.region == nil || $0.region == region }
        case "BE":
            return region == "vlg" ? flanders : []
        default:
            return []
        }
    }

    /// School holiday tokens on a `yyyy-MM-dd` day. Empty when none or when the region is unknown.
    public static func names(isoDate: String, country: String?, region: String?) -> Set<String> {
        Set(periods(country: country, region: region)
            .filter { isoDate >= $0.from && isoDate <= $0.until }
            .map(\.name))
    }
}
