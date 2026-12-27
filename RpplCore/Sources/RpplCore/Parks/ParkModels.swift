import Foundation

public struct ParkCoordinate: Codable, Hashable, Sendable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    public func meters(to other: ParkCoordinate) -> Double {
        GeoDistance.meters(fromLat: lat, fromLon: lon, toLat: other.lat, toLon: other.lon)
    }
}

/// Opaque string so unknown values round-trip (`cw`, `ccw`, `2.0`, …).
public struct ParkCableDirection: RawRepresentable, Codable, Equatable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue.lowercased()
    }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let clockwise = ParkCableDirection(rawValue: "cw")
    public static let counterClockwise = ParkCableDirection(rawValue: "ccw")
    public static let twoPointZero = ParkCableDirection(rawValue: "2.0")

    /// Loop cables return to the start; 2.0 cables run back and forth on one line.
    public var isLoop: Bool { self == .clockwise || self == .counterClockwise }
}

public struct ParkCablePoint: Codable, Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    public var start: Bool?

    public init(lat: Double, lon: Double, start: Bool? = nil) {
        self.lat = lat
        self.lon = lon
        self.start = start
    }

    public var coordinate: ParkCoordinate { ParkCoordinate(lat: lat, lon: lon) }
}

public struct ParkCableStart: Equatable, Sendable {
    public var point: ParkCablePoint
    /// Degrees clockwise from true north; nil when the cable has no second point.
    public var bearingDegrees: Double?
}

public struct ParkCable: Codable, Equatable, Sendable {
    public var name: String?
    public var direction: ParkCableDirection?
    public var description: String?
    /// Hardcoded length; wins over the length computed from `points`.
    public var lengthM: Double?
    /// Optional: satellite imagery is not always good enough to trace a cable.
    public var points: [ParkCablePoint]?

    enum CodingKeys: String, CodingKey {
        case name, direction, description, points
        case lengthM = "length_m"
    }

    public init(
        name: String? = nil,
        direction: ParkCableDirection? = nil,
        description: String? = nil,
        lengthM: Double? = nil,
        points: [ParkCablePoint]? = nil
    ) {
        self.name = name
        self.direction = direction
        self.description = description
        self.lengthM = lengthM
        self.points = points
    }

    /// Points flagged `start: true`; the first point when none is flagged.
    public var startPoints: [ParkCablePoint] { starts.map(\.point) }

    /// Start points with the travel bearing towards the next traced point (points are listed in travel order).
    public var starts: [ParkCableStart] {
        guard let points, !points.isEmpty else { return [] }
        var indices = points.indices.filter { points[$0].start == true }
        if indices.isEmpty { indices = [0] }
        return indices.map { index in
            let point = points[index]
            var bearing: Double?
            if points.count >= 2 {
                let next = points[(index + 1) % points.count]
                let distance = point.coordinate.meters(to: next.coordinate)
                if distance > 0.5 {
                    bearing = GeoBearing.degrees(
                        fromLat: point.lat, fromLon: point.lon, toLat: next.lat, toLon: next.lon
                    )
                }
            }
            return ParkCableStart(point: point, bearingDegrees: bearing)
        }
    }

    /// Sum of segments; loop cables (`cw` / `ccw`) include the closing segment.
    public var computedLengthM: Double? {
        guard let points, points.count >= 2 else { return nil }
        var total = 0.0
        for index in 1..<points.count {
            total += points[index - 1].coordinate.meters(to: points[index].coordinate)
        }
        if direction?.isLoop == true, points.count >= 3, let first = points.first, let last = points.last {
            total += last.coordinate.meters(to: first.coordinate)
        }
        return total
    }

    public var effectiveLengthM: Double? { lengthM ?? computedLengthM }
}

/// What a price is charged for, e.g. `hour`. The four keys below are shown in the reader's language;
/// anything else is free text and shown as written ("per season", "1,5 uur").
public enum ParkPriceUnit {
    public static let person = "person"
    public static let hour = "hour"
    public static let day = "day"
    public static let session = "session"

    public static let all = [person, hour, day, session]
}

/// One amount of a price: `€10` per hour, `€15` per 2 hours, `€38,50` for kids.
public struct ParkPriceOption: Codable, Equatable, Sendable {
    /// Exact decimal text, signed (`"12.5"`, `"-3"`): a discount is negative. The app formats it in the
    /// reader's number format; it is text so nothing is lost to float rounding. nil in a draft.
    public var amount: String?
    /// ISO 4217 code (`EUR`). nil reads as the currency of the other prices.
    public var currency: String?
    /// See `ParkPriceUnit`. nil is "just this amount".
    public var per: String?
    /// Who or what this amount is for ("kids up to 15", "own gear").
    public var note: String?
    /// Per-language variants of `per` / `note`, keyed by language tag (`nl`, `fr-BE`). When set, `per`
    /// / `note` hold the English variant (else the first by tag) for code that wants one string;
    /// show text through `resolvedPer` / `resolvedNote`. nil when the YAML is a plain string.
    public var perByLanguage: [String: String]?
    public var noteByLanguage: [String: String]?

    public init(
        amount: String? = nil, currency: String? = nil, per: String? = nil, note: String? = nil,
        perByLanguage: [String: String]? = nil, noteByLanguage: [String: String]? = nil
    ) {
        self.amount = amount
        self.currency = currency
        self.per = per
        self.note = note
        self.perByLanguage = perByLanguage
        self.noteByLanguage = noteByLanguage
    }

    enum CodingKeys: String, CodingKey { case amount, currency, per, note }

    /// `per` in the reader's language, else the park's main language, else as written.
    public func resolvedPer(
        readerLanguages: [String] = ParkLanguage.readerLanguages, parkLanguages: [String]? = nil
    ) -> String? {
        ParkLanguage.resolve(perByLanguage, fallback: per, readerLanguages: readerLanguages, parkLanguages: parkLanguages)
    }

    public func resolvedNote(
        readerLanguages: [String] = ParkLanguage.readerLanguages, parkLanguages: [String]? = nil
    ) -> String? {
        ParkLanguage.resolve(noteByLanguage, fallback: note, readerLanguages: readerLanguages, parkLanguages: parkLanguages)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(amount, forKey: .amount)
        try container.encodeIfPresent(currency, forKey: .currency)
        try LocalizedField.encode(&container, text: per, variants: perByLanguage, forKey: .per)
        try LocalizedField.encode(&container, text: note, variants: noteByLanguage, forKey: .note)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Written as text; a plain YAML number (`amount: 25`) reads the same.
        if let text = try? container.decodeIfPresent(String.self, forKey: .amount) {
            if case .amount(let parsed) = ParkPriceParser.parse(text) { amount = parsed.text } else { amount = text }
        } else if let number = try? container.decodeIfPresent(Double.self, forKey: .amount) {
            amount = ParkPriceParser.canonicalText(for: number)
        } else {
            amount = nil
        }
        currency = try container.decodeIfPresent(String.self, forKey: .currency)
        (per, perByLanguage) = try LocalizedField.decode(container, forKey: .per)
        (note, noteByLanguage) = try LocalizedField.decode(container, forKey: .note)
    }
}

/// A named price with one or more amounts: "Skis" at `€10` per hour and `€15` per 2 hours.
public struct ParkPrice: Codable, Equatable, Sendable {
    public var name: String
    public var options: [ParkPriceOption]

    public init(name: String, options: [ParkPriceOption] = []) {
        self.name = name
        self.options = options
    }

    enum CodingKeys: String, CodingKey { case name, options }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        options = try container.decodeIfPresent([ParkPriceOption].self, forKey: .options) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        if !options.isEmpty { try container.encode(options, forKey: .options) }
    }
}

public struct ParkLink: Codable, Equatable, Sendable {
    /// Opaque label (`instagram`, `facebook`, `booking`, …).
    public var kind: String
    public var url: String

    public init(kind: String, url: String) {
        self.kind = kind
        self.url = url
    }
}

public struct ParkHistoryEntry: Codable, Equatable, Sendable {
    public var date: String
    public var description: String

    public init(date: String, description: String) {
        self.date = date
        self.description = description
    }
}

/// Where to look up an ambient water-temperature reading for this park's water. `provider` and
/// `stationId` are opaque, provider-defined strings (like `DetectionCodes`) so a new provider —
/// another country's open-data API, for example — needs no change to this type.
public struct ParkWaterTemperatureSource: Codable, Equatable, Hashable, Sendable {
    /// Opaque provider id, e.g. `"rws_nl"` for Rijkswaterstaat WaterWebServices.
    public var provider: String
    /// Opaque, provider-defined station/location identifier.
    public var stationId: String

    enum CodingKeys: String, CodingKey {
        case provider
        case stationId = "station_id"
    }

    public init(provider: String, stationId: String) {
        self.provider = provider
        self.stationId = stationId
    }
}

public struct Park: Codable, Equatable, Hashable, Sendable, Identifiable {
    public static let currentVersion = 1

    public var version: Int
    public var id: String
    public var createdAt: String?
    public var updatedAt: String?
    public var history: [ParkHistoryEntry]?
    /// Credit for whoever wrote or last maintained this park file.
    public var author: String?
    /// On a user override of a bundled park: the bundled `updated_at` this edit was based on.
    public var basedOnUpdatedAt: String?
    /// On a user override of a bundled park: the bundled `history.count` this edit was based on.
    /// Catches same-day bundled content changes that `updated_at`/`basedOnUpdatedAt` (day
    /// granularity) can't tell apart from the version the override was made from.
    public var basedOnRevision: Int?

    public var name: String
    /// Name without place or business type ("Project 7 Cablepark"); nil = `name` is already short.
    /// Cable park, kabelpark, waterski and the like stay in it. Use `compactName` to read it.
    public var shortName: String?
    /// Languages the park works in, main language first (BCP-47: `nl-BE`, `fr-BE`, `en`). Long text
    /// is written in the first one; short text may carry a variant per language. nil = as written.
    public var languages: [String]?
    public var location: ParkCoordinate
    public var address: String?
    /// IANA identifier used to resolve "today" (defaults to Europe/Amsterdam).
    public var timezone: String?
    public var cables: [ParkCable]?
    public var opening: ParkOpening?
    public var phone: String?
    public var email: String?
    public var website: String?
    public var prices: [ParkPrice]?
    public var links: [ParkLink]?
    /// Pages the park's data was read from (an import in the editor adds them). A rescan starts here, so
    /// the person does not have to enter the links again. The park's `website` is always a starting point too.
    public var sources: [String]?
    public var description: String?
    public var facilities: [String]?
    /// Optional source for an estimated ambient water temperature at this park (nearest official
    /// station, not a sensor at the park itself). Absent means the feature has nothing to show here.
    public var waterTemperature: ParkWaterTemperatureSource?
    /// Whether this park's booking system is Wakesys (shared across several parks). Absent/`nil`
    /// means unknown/not Wakesys; defaults to `false` at call sites, not on decode.
    public var wakesys: Bool?
    /// The park is gone for good. It is kept (not deleted) so old sessions can still reference it,
    /// but it is left out of the list and map. Use `isListed`.
    public var permanentlyClosed: Bool?

    enum CodingKeys: String, CodingKey {
        case version, id, history, author, name, languages, location, address, timezone, cables, opening
        case phone, email, website, prices, links, sources, description, facilities, wakesys
        case permanentlyClosed = "permanently_closed"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case basedOnUpdatedAt = "based_on_updated_at"
        case basedOnRevision = "based_on_revision"
        case waterTemperature = "water_temperature"
        case shortName = "short_name"
    }

    public init(
        version: Int = Park.currentVersion,
        id: String,
        name: String,
        shortName: String? = nil,
        languages: [String]? = nil,
        location: ParkCoordinate,
        address: String? = nil,
        timezone: String? = nil,
        cables: [ParkCable]? = nil,
        opening: ParkOpening? = nil,
        phone: String? = nil,
        email: String? = nil,
        website: String? = nil,
        prices: [ParkPrice]? = nil,
        links: [ParkLink]? = nil,
        sources: [String]? = nil,
        description: String? = nil,
        facilities: [String]? = nil,
        waterTemperature: ParkWaterTemperatureSource? = nil,
        wakesys: Bool? = nil,
        permanentlyClosed: Bool? = nil,
        createdAt: String? = nil,
        updatedAt: String? = nil,
        history: [ParkHistoryEntry]? = nil,
        author: String? = nil,
        basedOnUpdatedAt: String? = nil,
        basedOnRevision: Int? = nil
    ) {
        self.version = version
        self.id = id
        self.name = name
        self.shortName = shortName
        self.languages = languages
        self.location = location
        self.address = address
        self.timezone = timezone
        self.cables = cables
        self.opening = opening
        self.phone = phone
        self.email = email
        self.website = website
        self.prices = prices
        self.links = links
        self.sources = sources
        self.description = description
        self.facilities = facilities
        self.waterTemperature = waterTemperature
        self.wakesys = wakesys
        self.permanentlyClosed = permanentlyClosed
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.history = history
        self.author = author
        self.basedOnUpdatedAt = basedOnUpdatedAt
        self.basedOnRevision = basedOnRevision
    }

    /// False for a permanently closed park: hidden from the list and map, still resolvable by id.
    public var isListed: Bool { permanentlyClosed != true }

    /// Whether this file is a later revision than `other` (same park): `updated_at`, then history length.
    public func isRevisionNewer(than other: Park) -> Bool {
        let mine = updatedAt ?? "", theirs = other.updatedAt ?? ""
        if mine != theirs { return mine > theirs }
        return (history?.count ?? 0) > (other.history?.count ?? 0)
    }

    /// `id` alone: cheaper than hashing `cables`/`history`, and still consistent with `==`.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    /// `shortName` when set, else `name`: for headers, widgets, session labels and tight spaces.
    public var compactName: String {
        let short = shortName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return short.isEmpty ? name : short
    }

    public var resolvedTimeZone: TimeZone {
        timezone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "Europe/Amsterdam") ?? .current
    }

    /// `updated_at` (`yyyy-MM-dd`) as a date at noon in the park's time zone.
    public var lastUpdated: Date? {
        guard let updatedAt else { return nil }
        let parts = updatedAt.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = resolvedTimeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// Today's opening windows and available slots in the park's own time zone.
    public func schedule(on date: Date = AppClock.now) -> ParkDaySchedule {
        ParkSchedule.day(for: opening, on: date, timeZone: resolvedTimeZone)
    }

    /// When the park opens again after `date`, only if the schedule says so for certain.
    public func nextOpening(after date: Date = AppClock.now) -> ParkNextOpening? {
        ParkSchedule.nextOpening(for: opening, after: date, timeZone: resolvedTimeZone)
    }

    /// Whether the park is open right now (or opens later today), opens tomorrow, or is closed
    /// beyond that — accounting for the current time, not just today's date.
    public func openStatus(at date: Date = AppClock.now) -> ParkOpenStatus {
        ParkSchedule.status(for: opening, at: date, timeZone: resolvedTimeZone)
    }

    /// Same as `openStatus(at:)`, plus the window that status is about (for `.openToday`).
    public func openStatusDetail(at date: Date = AppClock.now) -> ParkOpenStatusDetail {
        ParkSchedule.statusDetail(for: opening, at: date, timeZone: resolvedTimeZone)
    }

    /// Exceptions (extra openings, closures, events) still ahead, one entry per day.
    public func upcomingExceptions(from date: Date = AppClock.now, days: Int = 90) -> [ParkExceptionOccurrence] {
        ParkSchedule.upcomingExceptions(
            for: opening,
            from: date,
            days: days,
            timeZone: resolvedTimeZone
        )
    }

    /// Same exceptions, with consecutive identical days merged into one period.
    public func upcomingExceptionPeriods(from date: Date = AppClock.now, days: Int = 90) -> [ParkExceptionPeriod] {
        ParkExceptionPeriod.grouping(upcomingExceptions(from: date, days: days))
    }
}

/// Opaque-string values for `SessionManifest.parkIdSource`.
public enum SessionParkSource {
    public static let auto = "auto"
    public static let manual = "manual"
}
