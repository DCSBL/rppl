import Foundation

/// Public holidays per country, computed from the date alone (no data file to keep up to date).
/// A rule, slot or exception can name them with `holidays:`, so "Easter Sunday uses weekend hours"
/// works in every year. Countries: NL, BE, DE and GB (England and Wales rules).
///
/// The country comes from the park's time zone; `region` (a German state such as `BY`) switches
/// on the holidays that only some states have.
public enum ParkHolidays {
    /// Token that matches any public holiday.
    public static let any = "any"

    public static func country(for timeZone: TimeZone) -> String? {
        switch timeZone.identifier {
        case "Europe/Amsterdam": return "NL"
        case "Europe/Brussels": return "BE"
        case "Europe/Berlin", "Europe/Busingen": return "DE"
        case "Europe/London": return "GB"
        default: return nil
        }
    }

    /// Holiday tokens (snake_case, English) that fall on this day. Empty when none.
    public static func names(year: Int, month: Int, day: Int, country: String?, region: String? = nil) -> Set<String> {
        guard let country else { return [] }
        let table = holidays(year: year, country: country, region: region?.uppercased())
        return Set(table.filter { $0.value.month == month && $0.value.day == day }.keys)
    }

    /// The holiday tokens of a whole year by day (`month * 100 + day`), for a search that asks many
    /// days of the same year. Holds the same tokens as `names(year:month:day:country:region:)`.
    static func byDay(year: Int, country: String?, region: String? = nil) -> [Int: Set<String>] {
        guard let country else { return [:] }
        var result: [Int: Set<String>] = [:]
        for (name, day) in holidays(year: year, country: country, region: region?.uppercased()) {
            result[day.month * 100 + day.day, default: []].insert(name)
        }
        return result
    }

    /// Every token that exists for a country (used to validate YAML and to document it).
    public static func knownNames(country: String) -> Set<String> {
        Set(holidays(year: 2027, country: country, region: "ALL").keys)
    }

    /// Western Easter Sunday (anonymous Gregorian algorithm).
    static func easter(year: Int) -> (month: Int, day: Int) {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return (month, day)
    }

    private struct MonthDay { var month: Int; var day: Int }

    /// Made once: a year's table asks for it some twenty times.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date(timeIntervalSince1970: 0)
    }

    private static func monthDay(_ date: Date) -> MonthDay {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return MonthDay(month: parts.month ?? 1, day: parts.day ?? 1)
    }

    private static func offset(_ base: Date, _ days: Int) -> MonthDay {
        monthDay(calendar.date(byAdding: .day, value: days, to: base) ?? base)
    }

    /// 1 = Sunday … 7 = Saturday.
    private static func weekday(_ year: Int, _ month: Int, _ day: Int) -> Int {
        calendar.component(.weekday, from: date(year, month, day))
    }

    /// Day of the month of the first (`n` = 1) or last (`n` = -1) `weekday` in a month.
    private static func nthWeekday(_ weekdayNumber: Int, n: Int, year: Int, month: Int) -> Int {
        let length = calendar.range(of: .day, in: .month, for: date(year, month, 1))?.count ?? 30
        if n > 0 {
            let first = weekday(year, month, 1)
            return 1 + (weekdayNumber - first + 7) % 7 + (n - 1) * 7
        }
        let last = weekday(year, month, length)
        return length - (last - weekdayNumber + 7) % 7
    }

    /// UK substitute day: a holiday on a weekend moves to the next free weekday.
    private static func substitute(_ year: Int, _ month: Int, _ day: Int, taken: Set<Int> = []) -> MonthDay {
        var current = date(year, month, day)
        while true {
            let wd = calendar.component(.weekday, from: current)
            let md = monthDay(current)
            if wd != 1, wd != 7, !(taken.contains(md.month * 100 + md.day)) { return md }
            current = calendar.date(byAdding: .day, value: 1, to: current) ?? current
        }
    }

    private static func holidays(year: Int, country: String, region: String?) -> [String: MonthDay] {
        let easterSunday = easter(year: year)
        let easterDate = date(year, easterSunday.month, easterSunday.day)
        func has(_ regions: [String]) -> Bool { region == "ALL" || (region.map(regions.contains) ?? false) }

        var table: [String: MonthDay] = [
            "good_friday": offset(easterDate, -2),
            "easter_sunday": MonthDay(month: easterSunday.month, day: easterSunday.day),
            "easter_monday": offset(easterDate, 1),
        ]
        switch country {
        case "NL":
            table["new_year"] = MonthDay(month: 1, day: 1)
            table["ascension"] = offset(easterDate, 39)
            table["pentecost_sunday"] = offset(easterDate, 49)
            table["pentecost_monday"] = offset(easterDate, 50)
            table["christmas_day"] = MonthDay(month: 12, day: 25)
            table["boxing_day"] = MonthDay(month: 12, day: 26)
            // King's Day is 27 April, or 26 April when that is a Sunday.
            table["kings_day"] = weekday(year, 4, 27) == 1 ? MonthDay(month: 4, day: 26) : MonthDay(month: 4, day: 27)
        case "BE":
            table["good_friday"] = nil
            table["new_year"] = MonthDay(month: 1, day: 1)
            table["labour_day"] = MonthDay(month: 5, day: 1)
            table["ascension"] = offset(easterDate, 39)
            table["pentecost_sunday"] = offset(easterDate, 49)
            table["pentecost_monday"] = offset(easterDate, 50)
            table["national_day"] = MonthDay(month: 7, day: 21)
            table["assumption"] = MonthDay(month: 8, day: 15)
            table["all_saints"] = MonthDay(month: 11, day: 1)
            table["armistice_day"] = MonthDay(month: 11, day: 11)
            table["christmas_day"] = MonthDay(month: 12, day: 25)
        case "DE":
            table["new_year"] = MonthDay(month: 1, day: 1)
            table["labour_day"] = MonthDay(month: 5, day: 1)
            table["ascension"] = offset(easterDate, 39)
            table["pentecost_sunday"] = offset(easterDate, 49)
            table["pentecost_monday"] = offset(easterDate, 50)
            table["german_unity_day"] = MonthDay(month: 10, day: 3)
            table["christmas_day"] = MonthDay(month: 12, day: 25)
            table["boxing_day"] = MonthDay(month: 12, day: 26)
            if has(["BW", "BY", "ST"]) { table["epiphany"] = MonthDay(month: 1, day: 6) }
            if has(["BW", "BY", "HE", "NW", "RP", "SL"]) { table["corpus_christi"] = offset(easterDate, 60) }
            if has(["BY", "SL"]) { table["assumption"] = MonthDay(month: 8, day: 15) }
            if has(["BB", "HB", "HH", "MV", "NI", "SN", "ST", "SH", "TH"]) {
                table["reformation_day"] = MonthDay(month: 10, day: 31)
            }
            if has(["BW", "BY", "NW", "RP", "SL"]) { table["all_saints"] = MonthDay(month: 11, day: 1) }
            if has(["SN"]) {
                // Wednesday before 23 November.
                let day = nthWeekday(4, n: -1, year: year, month: 11)
                var repentance = day
                while repentance >= 23 { repentance -= 7 }
                table["repentance_day"] = MonthDay(month: 11, day: repentance)
            }
        case "GB":
            let newYear = substitute(year, 1, 1)
            table["new_year"] = newYear
            table["early_may_bank_holiday"] = MonthDay(month: 5, day: nthWeekday(2, n: 1, year: year, month: 5))
            table["spring_bank_holiday"] = MonthDay(month: 5, day: nthWeekday(2, n: -1, year: year, month: 5))
            table["summer_bank_holiday"] = MonthDay(month: 8, day: nthWeekday(2, n: -1, year: year, month: 8))
            let christmas = substitute(year, 12, 25)
            table["christmas_day"] = christmas
            table["boxing_day"] = substitute(year, 12, 26, taken: [christmas.month * 100 + christmas.day])
        default:
            return [:]
        }
        return table
    }
}
