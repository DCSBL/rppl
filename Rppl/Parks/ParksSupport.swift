import CoreLocation
import MapKit
import Observation
import RpplCore
import SwiftUI
import UIKit
import WeatherKit
import WidgetKit

/// Whether the Nearby sort can use a location fix right now.
enum ParksLocationAvailability: Equatable {
    case available
    case notDetermined
    case denied
    case servicesDisabled
}

enum ParksMapDefaults {
    /// Opening view of the parks map: all of the Netherlands, never the person's location (that is
    /// the recenter button's job). Centered a bit north of the country's middle so the country
    /// sits clear of the floating header.
    static let netherlands = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 52.35, longitude: 5.3),
        span: MKCoordinateSpan(latitudeDelta: 3.4, longitudeDelta: 4.6)
    )

    /// All of Belgium, framed the same way as `netherlands`.
    static let belgium = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 50.95, longitude: 4.6),
        span: MKCoordinateSpan(latitudeDelta: 2.6, longitudeDelta: 3.6)
    )

    /// All of Germany, framed the same way as `netherlands`.
    static let germany = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.9, longitude: 10.4),
        span: MKCoordinateSpan(latitudeDelta: 8.6, longitudeDelta: 10.5)
    )

    /// Around Rotterdam, for the screenshots (`-rpplUITestParksMapRotterdam`): a Duo-sized map of all the Netherlands
    /// is a heap of pins on top of each other.
    static let rotterdam = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.95, longitude: 4.55),
        span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.9)
    )

    /// The country shown on opening, from the device's region setting (not the location, so no
    /// permission is needed). Only countries we have parks for are listed; any other region
    /// falls back to the Netherlands. A country needs a new entry here and a line in
    /// `Docs/Parks.md` ("Opening view of the map").
    static func opening(for region: Locale.Region? = Locale.current.region) -> MKCoordinateRegion {
        if ProcessInfo.processInfo.arguments.contains("-rpplUITestParksMapRotterdam") { return rotterdam }
        switch region?.identifier {
        case "BE": return belgium
        case "DE": return germany
        default: return netherlands
        }
    }
}

/// One-shot iPhone location fix for "nearby" sorting. Denied or unavailable simply means no distances.
///
/// Two entry points, both one-shot — callers trigger them on view appear and on return from
/// background, never continuously, so the Nearby sort doesn't reorder mid-use:
/// - `refresh()` never shows a system sheet: it takes a fix only when access was already granted.
///   Safe from any view that merely *can* use a location.
/// - `requestAccess()` also asks while access is undecided. Call it only where the person is
///   looking at, or just tapped, something that needs their location.
@Observable
@MainActor
final class ParksLocationProvider: NSObject, CLLocationManagerDelegate {
    private(set) var coordinate: ParkCoordinate?
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var servicesEnabled = true
    private let manager = CLLocationManager()

    var availability: ParksLocationAvailability {
        guard servicesEnabled else { return .servicesDisabled }
        switch authorizationStatus {
        case .notDetermined: return .notDetermined
        case .restricted, .denied: return .denied
        case .authorizedWhenInUse, .authorizedAlways: return .available
        @unknown default: return .notDetermined
        }
    }

    override init() {
        authorizationStatus = .notDetermined
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        authorizationStatus = manager.authorizationStatus
    }

    func refresh() {
        authorizationStatus = manager.authorizationStatus
        // `locationServicesEnabled()` can block, so query it off the main thread.
        Task { [weak self] in
            let enabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
            self?.servicesEnabled = enabled
        }
        switch authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func requestAccess() {
        // UI tests: the system alert and XCTest's auto-dismiss kept re-triggering each other and hung the run.
        if manager.authorizationStatus == .notDetermined, !UITestFixtures.isActive {
            manager.requestWhenInUseAuthorization()
        }
        refresh()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let fix = ParkCoordinate(lat: last.coordinate.latitude, lon: last.coordinate.longitude)
        Task { @MainActor in self.coordinate = fix }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        WakeLog.debug(.ui, "parks location: \(error.localizedDescription)")
    }
}

@Observable
@MainActor
final class ParkFavorites {
    static let shared = ParkFavorites()

    private static let key = "rppl.favoriteParkIDs"
    private(set) var ids: Set<String>

    init() {
        ids = Set(UserDefaults.standard.stringArray(forKey: Self.key) ?? [])
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if !ids.insert(id).inserted { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted(), forKey: Self.key)
        publishToWidgets()
    }

    /// The Top parks widget lists starred parks; it cannot read the app's own defaults.
    func publishToWidgets() {
        let starred = ids.sorted()
        if ParkWidgetSnapshotStore.update({ $0.favoriteIDs = starred }) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}

enum ParkNavigation {
    /// Hands the park to Apple Maps with driving directions.
    static func openDirections(to park: Park) {
        let item = MKMapItem(
            location: CLLocation(latitude: park.location.lat, longitude: park.location.lon),
            address: nil
        )
        item.name = park.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }

    static var appSettingsURL: URL? { URL(string: UIApplication.openSettingsURLString) }
}

/// Shown in place of the Nearby-sorted list when there's no location fix to sort by.
struct ParksLocationNeededCard: View {
    let availability: ParksLocationAvailability
    let onRequestAccess: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.rpplText)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Color.rpplMuted)
            if let buttonTitle {
                Button(buttonTitle, action: buttonAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.rpplAccent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .logbookCardChrome()
    }

    private var title: String {
        switch availability {
        case .servicesDisabled: String(localized: "Location Services is off")
        case .notDetermined, .denied, .available: String(localized: "Location needed")
        }
    }

    private var message: String {
        switch availability {
        case .notDetermined:
            String(localized: "Allow location access to sort parks by distance.")
        case .denied:
            String(localized: "Location access was denied. Turn it on in Settings to sort parks by distance.")
        case .servicesDisabled:
            String(
                localized: "Turn on Location Services in Settings > Privacy & Security to sort parks by distance."
            )
        case .available:
            ""
        }
    }

    private var buttonTitle: String? {
        switch availability {
        case .notDetermined: String(localized: "Grant Access")
        case .denied: String(localized: "Open Settings")
        case .servicesDisabled, .available: nil
        }
    }

    private var buttonAction: () -> Void {
        switch availability {
        case .notDetermined: onRequestAccess
        case .denied: onOpenSettings
        case .servicesDisabled, .available: {}
        }
    }
}

enum ParkFormatting {
    static func visits(_ count: Int) -> String {
        String(localized: "\(count) visits")
    }

    static func time(_ minutes: Int) -> String {
        ParkSchedule.displayTime(minutes: minutes)
    }

    /// The closing time of a window; `sunset` stays English in every locale and is not calculated.
    static func end(_ window: ParkTimeWindow) -> String {
        window.endsAtSunset ? "sunset" : time(window.endMinute)
    }

    static func window(_ window: ParkTimeWindow) -> String {
        "\(time(window.startMinute)) – \(end(window))"
    }

    static func slot(_ slot: ParkSlot) -> String {
        "\(clock(slot.start)) – \(clock(slot.end))"
    }

    /// A stored `HH:mm` in the reader's clock style; anything unreadable as written.
    private static func clock(_ text: String) -> String {
        ParkSchedule.minutes(text).map(time) ?? text
    }

    static func days(_ tokens: [String]?) -> String? {
        guard let tokens, !tokens.isEmpty else { return nil }
        return tokens.map { dayName($0) }.joined(separator: ", ")
    }

    /// Slang: a cable that goes round is "full size"; a 2-point cable is "2.0".
    static func cableType(_ direction: ParkCableDirection?) -> String? {
        switch direction {
        case .some(.clockwise), .some(.counterClockwise): String(localized: "Full size")
        case .some(.twoPointZero): String(localized: "2.0")
        case .some(let other): other.rawValue
        case .none: nil
        }
    }

    /// Travel direction of a loop cable; 2.0 cables have none.
    static func loopDirection(_ direction: ParkCableDirection?) -> String? {
        switch direction {
        case .some(.clockwise): String(localized: "Clockwise")
        case .some(.counterClockwise): String(localized: "Counter-clockwise")
        default: nil
        }
    }

    /// "1 hour or 2 hours" from booking durations in minutes.
    static func bookingDurations(_ minutes: [Int]?) -> String? {
        guard let minutes, !minutes.isEmpty else { return nil }
        return minutes
            .map { Duration.seconds($0 * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide)) }
            .formatted(.list(type: .or))
    }

    static func monthName(_ month: Int?) -> String {
        guard let month, (1...12).contains(month) else { return String(localized: "All year") }
        return Calendar.current.standaloneMonthSymbols[month - 1].capitalized
    }

    /// "Closed", or "Closed · Wind" when a `closed` exception with a label caused it.
    static func closedText(_ day: ParkDaySchedule) -> String {
        guard let label = day.notices.first(where: { $0.kind == ParkExceptionKind.closed })?.label, !label.isEmpty else {
            return String(localized: "Closed")
        }
        return String(localized: "Closed · \(label)")
    }

    static func exceptionKind(_ kind: String) -> String {
        switch kind {
        case ParkExceptionKind.hours: String(localized: "Changed hours")
        case ParkExceptionKind.extra: String(localized: "Extra opening")
        case ParkExceptionKind.closed: String(localized: "Closed")
        case ParkExceptionKind.event: String(localized: "Event")
        default: kind
        }
    }

    /// "Tue, Sep 29" for a `yyyy-MM-dd` exception date in the park's time zone.
    static func exceptionDate(_ iso: String, in park: Park) -> String {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = park.resolvedTimeZone
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
        else { return iso }
        return date.formatted(Date.FormatStyle(timeZone: park.resolvedTimeZone).weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "vr 1 jan" for one day, "vr 1 jan – di 9 mrt" for a period.
    static func exceptionPeriod(_ period: ParkExceptionPeriod, in park: Park) -> String {
        let from = exceptionDate(period.from, in: park)
        if period.isSingleDay { return from }
        return "\(from) – \(exceptionDate(period.until, in: park))"
    }

    static func openFromTo(_ window: ParkTimeWindow) -> String {
        let from = time(window.startMinute)
        let to = end(window)
        return String(localized: "Open from \(from) to \(to)")
    }

    /// YAML labels often repeat the month ("September"); those add nothing next to a month heading.
    static func isMonthLabel(_ label: String) -> Bool {
        var english = Calendar(identifier: .gregorian)
        english.locale = Locale(identifier: "en_US")
        return english.standaloneMonthSymbols.contains { $0.caseInsensitiveCompare(label) == .orderedSame }
    }

    static func currentMonth(in park: Park, now: Date = AppClock.now) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = park.resolvedTimeZone
        return calendar.component(.month, from: now)
    }

    private static func dayName(_ token: String) -> String {
        switch token.lowercased() {
        case "daily", "all": String(localized: "Daily")
        case "weekdays": String(localized: "Mon–Fri")
        case "weekend": String(localized: "Sat–Sun")
        case "mon": String(localized: "Mon")
        case "tue": String(localized: "Tue")
        case "wed": String(localized: "Wed")
        case "thu": String(localized: "Thu")
        case "fri": String(localized: "Fri")
        case "sat": String(localized: "Sat")
        case "sun": String(localized: "Sun")
        default: token
        }
    }
}

struct ParkWeather: Equatable, Sendable {
    var temperatureCelsius: Double
    var windKmh: Double
    /// Meteorological "wind from" bearing, degrees clockwise from true north.
    var windDirectionDegrees: Double
    var isHighUV: Bool
    var rainForecast: RainForecast
    /// What the sky of the park scene shows now: cloud, rain, thunder, fog.
    var conditions: SessionWeather?
    var markLightURL: URL?
    var markDarkURL: URL?
    var legalURL: URL?

    /// Mark and legal page for this reading. When the attribution fetch failed, the weather still
    /// shows, so this falls back to the "Apple Weather" text and Apple's legal page.
    var attribution: WeatherAttributionInfo {
        WeatherAttributionInfo(
            markLightURL: markLightURL,
            markDarkURL: markDarkURL,
            legalURL: legalURL ?? WeatherAttributionInfo.fallbackLegalURL
        )
    }
}

/// One day of WeatherKit's daily forecast (about ten days ahead) for the planned-day card.
struct ParkDayForecast: Equatable, Sendable {
    var date: Date
    var lowCelsius: Double
    var highCelsius: Double
    var windKmh: Double
    var windDirectionDegrees: Double
    var rainChance: Double
    var isHighUV: Bool
    var attribution: WeatherAttributionInfo
}

/// Current air temperature and wind at a park via WeatherKit. Failures just hide the weather row.
///
/// Shared (`.shared`) rather than per-view so the cache and rate limit below apply across
/// park-detail navigations. WeatherKit calls are capped per month, so each
/// location (coarse grid, see `WeatherFetchThrottle`) hits the network at most once per hour —
/// failed attempts included. Within that hour callers get the cached value, or nil after a failure.
@Observable
@MainActor
final class ParksWeatherProvider {
    static let shared = ParksWeatherProvider()

    private var cache: [String: ParkWeather] = [:]
    private var throttle = WeatherFetchThrottle()
    private var inFlight: [String: Task<ParkWeather?, Never>] = [:]
    private var dailyCache: [String: [ParkDayForecast]] = [:]
    private var dailyThrottle = WeatherFetchThrottle()
    private static let fetchTimeout: TimeInterval = 8

    func weather(for park: Park) async -> ParkWeather? {
        let lat = park.location.lat
        let lon = park.location.lon
        let key = WeatherFetchThrottle.key(latitude: lat, longitude: lon)
        if let task = inFlight[key] {
            return await task.value
        }
        guard throttle.canFetch(latitude: lat, longitude: lon) else {
            return cache[key]
        }
        throttle.recordAttempt(latitude: lat, longitude: lon)
        let task = Task { await self.fetch(location: CLLocation(latitude: lat, longitude: lon), key: key) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// Forecast for one day, nil when WeatherKit has none that far ahead or the fetch failed. Shares the
    /// hourly rate limit, with its own slot per location since this is a separate API call.
    func forecast(for park: Park, on day: Date) async -> ParkDayForecast? {
        let lat = park.location.lat
        let lon = park.location.lon
        let key = WeatherFetchThrottle.key(latitude: lat, longitude: lon)
        if dailyThrottle.canFetch(latitude: lat, longitude: lon) {
            dailyThrottle.recordAttempt(latitude: lat, longitude: lon)
            dailyCache[key] = await fetchDaily(location: CLLocation(latitude: lat, longitude: lon))
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = park.resolvedTimeZone
        return dailyCache[key]?.first { calendar.isDate($0.date, inSameDayAs: day) }
    }

    private func fetchDaily(location: CLLocation) async -> [ParkDayForecast] {
        do {
            return try await Self.withTimeout(Self.fetchTimeout) {
                let service = WeatherService.shared
                let daily = try await service.weather(for: location, including: .daily)
                let attribution = try? await service.attribution
                let info = WeatherAttributionInfo(
                    markLightURL: attribution?.combinedMarkLightURL,
                    markDarkURL: attribution?.combinedMarkDarkURL,
                    legalURL: attribution?.legalPageURL ?? WeatherAttributionInfo.fallbackLegalURL
                )
                return daily.map {
                    ParkDayForecast(
                        date: $0.date,
                        lowCelsius: $0.lowTemperature.converted(to: .celsius).value,
                        highCelsius: $0.highTemperature.converted(to: .celsius).value,
                        windKmh: $0.wind.speed.converted(to: .kilometersPerHour).value,
                        windDirectionDegrees: $0.wind.direction.converted(to: .degrees).value,
                        rainChance: $0.precipitationChance,
                        isHighUV: $0.uvIndex.category >= .high,
                        attribution: info
                    )
                }
            }
        } catch {
            WakeLog.error(.ui, "park day forecast: \(error)")
            return []
        }
    }

    private func fetch(location: CLLocation, key: String) async -> ParkWeather? {
        do {
            let result = try await Self.withTimeout(Self.fetchTimeout) {
                let service = WeatherService.shared
                let (current, hourly) = try await service.weather(for: location, including: .current, .hourly)
                let attribution = try? await service.attribution
                let rainChances = hourly.map { HourlyRainChance(date: $0.date, chance: $0.precipitationChance) }
                let temperature = current.temperature.converted(to: .celsius).value
                let humidity = current.humidity * 100
                let wind = current.wind.speed.converted(to: .kilometersPerHour).value
                // The hour that is under way tells how much rain falls now.
                let hour = hourly.forecast.min { abs($0.date.timeIntervalSinceNow) < abs($1.date.timeIntervalSinceNow) }
                let reported = current.visibility.converted(to: .meters).value
                let conditions = SessionWeather(
                    temperatureCelsius: temperature,
                    humidityPercent: humidity,
                    windSpeedKmh: wind,
                    windDirectionDegrees: current.wind.direction.converted(to: .degrees).value,
                    precipitationMmPerHour: hour?.precipitationAmount.converted(to: .millimeters).value,
                    cloudCoverPercent: current.cloudCover * 100,
                    conditionCode: current.condition.rawValue,
                    visibilityMeters: FogEstimate.visibilityMeters(
                        reported: reported > 0 ? reported : nil,
                        temperatureCelsius: temperature,
                        dewPointCelsius: current.dewPoint.converted(to: .celsius).value,
                        humidityPercent: humidity,
                        lowCloudPercent: (hour?.cloudCoverByAltitude.low ?? current.cloudCover) * 100,
                        windSpeedKmh: wind
                    )
                )
                return ParkWeather(
                    temperatureCelsius: current.temperature.converted(to: .celsius).value,
                    windKmh: current.wind.speed.converted(to: .kilometersPerHour).value,
                    windDirectionDegrees: current.wind.direction.converted(to: .degrees).value,
                    isHighUV: current.uvIndex.category >= .high,
                    rainForecast: RainForecastPlanner.forecast(from: rainChances),
                    conditions: conditions,
                    markLightURL: attribution?.combinedMarkLightURL,
                    markDarkURL: attribution?.combinedMarkDarkURL,
                    legalURL: attribution?.legalPageURL
                )
            }
            cache[key] = result
            return result
        } catch is ParksWeatherTimeoutError {
            WakeLog.debug(.ui, "park weather: timed out")
            cache[key] = nil
            return nil
        } catch {
            WakeLog.error(.ui, "park weather: \(error)")
            cache[key] = nil
            return nil
        }
    }

    private static func withTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw ParksWeatherTimeoutError()
            }
            guard let result = try await group.next() else {
                throw ParksWeatherTimeoutError()
            }
            group.cancelAll()
            return result
        }
    }
}

private struct ParksWeatherTimeoutError: Error {}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private struct Arrangement {
        var size: CGSize
        var frames: [CGRect]
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            // Wider than the row (a chip at an accessibility text size): it gets the row's width and wraps.
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return Arrangement(size: CGSize(width: maxX, height: y + rowHeight), frames: frames)
    }
}

struct ParkChip: View {
    @Environment(\.isOnParkScene) private var isOnParkScene
    let text: String
    var systemImage: String?
    var tint: Color = Color.rpplText
    var fill: Color = Color.rpplFill

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(isOnParkScene ? .white : tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isOnParkScene ? Color.black.opacity(0.3) : fill, in: Capsule())
    }
}

/// One cable on a park card: direction symbol and length. A 2.0 cable is tinted like the other 2.0 hints.
struct ParkCableBadge: View {
    let cable: ParkCable

    /// A cable without a direction and without a length has nothing to show.
    static func shows(_ cable: ParkCable) -> Bool {
        cable.direction != nil || cable.effectiveLengthM != nil
    }

    private var isTwoPointZero: Bool { cable.direction == .twoPointZero }

    private var symbol: String? {
        switch cable.direction {
        case .some(.clockwise): "arrow.clockwise"
        case .some(.counterClockwise): "arrow.counterclockwise"
        case .some(.twoPointZero): "arrow.left.and.right"
        default: nil
        }
    }

    /// Both kinds are tinted so a cable stands apart from the plain distance and opening chips.
    private var tint: Color { isTwoPointZero ? Color.rpplAccent : Color.rpplMetricLaps }

    private var length: String? { cable.effectiveLengthM.map { DistanceFormat.meters($0) } }

    var body: some View {
        // An untraced 2.0 still says "2.0"; the others have nothing but the symbol, which the label spells out.
        ParkChip(
            text: length ?? (isTwoPointZero ? ParkFormatting.cableType(cable.direction) ?? "" : ""),
            systemImage: symbol,
            tint: tint,
            fill: tint.opacity(0.22)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [ParkFormatting.loopDirection(cable.direction) ?? ParkFormatting.cableType(cable.direction), length]
                .compactMap { $0 }.joined(separator: ", ")
        )
    }
}

extension ParkOpenStatus {
    var badgeText: String {
        switch self {
        case .openToday: String(localized: "Open today")
        case .opensTomorrow: String(localized: "Opens tomorrow")
        case .closed: String(localized: "Closed")
        case .unknown: String(localized: "Opening hours unknown")
        }
    }

}

extension ParkOpenStatusDetail {
    /// Green = open now, yellow = opens later today or tomorrow, red = closed (same as the widgets).
    var badgeColor: Color {
        switch status {
        case .openToday: windowHasStarted == false ? .yellow : .green
        case .opensTomorrow: .yellow
        case .closed: .red
        case .unknown: .gray
        }
    }

    /// Shape twin of `badgeColor` for Differentiate Without Color.
    var badgeSymbol: String {
        switch status {
        case .openToday: windowHasStarted == false ? "clock" : "checkmark"
        case .opensTomorrow: "clock"
        case .closed: "xmark"
        case .unknown: "questionmark"
        }
    }
}

/// Park-list open/closed chip: no date filter shows today's status against the current time
/// ("open until 20:00" / "opens 15:00–20:00"); an active date filter shows that date's own
/// schedule instead, regardless of what time it is right now — a park closed *right now* still
/// reads green when the filtered date is open. "Opens tomorrow" and "Closed" never gain a time,
/// they're plain status, not a window.
enum ParkStatusBadge {
    /// What a park's badge says in one minute. A closed park looks up to a year ahead for its next opening, and a list
    /// asks again for every card each time it is drawn.
    private struct Moment: Hashable {
        let park: Park
        let filterDate: Date?
        let minute: Int
    }

    private static var known: [Moment: (text: String, color: Color)?] = [:]

    static func text(for park: Park, filterDate: Date?, now: Date = AppClock.now) -> (text: String, color: Color)? {
        let moment = Moment(park: park, filterDate: filterDate, minute: Int(now.timeIntervalSinceReferenceDate / 60))
        if let badge = known[moment] { return badge }
        // The minute before is of no use any more.
        if known.count > 400 { known.removeAll(keepingCapacity: true) }
        let badge = worked(for: park, filterDate: filterDate, now: now)
        known.updateValue(badge, forKey: moment)
        return badge
    }

    /// A park and a quarter of an hour. The next opening only changes at midnight in the park's time zone, and every
    /// time zone is a whole number of quarters off.
    private struct Quarter: Hashable {
        let park: Park
        let quarter: Int
    }

    private static var knownNext: [Quarter: ParkNextOpening?] = [:]

    /// `park.nextOpening(after:)`, worked out once. It can look a year ahead, too much for every `body`.
    static func nextOpening(for park: Park, now: Date = AppClock.now) -> ParkNextOpening? {
        let quarter = Quarter(park: park, quarter: Int((now.timeIntervalSinceReferenceDate / 900).rounded(.down)))
        if let next = knownNext[quarter] { return next }
        if knownNext.count > 400 { knownNext.removeAll(keepingCapacity: true) }
        let next = park.nextOpening(after: now)
        knownNext.updateValue(next, forKey: quarter)
        return next
    }

    private static func worked(for park: Park, filterDate: Date?, now: Date) -> (text: String, color: Color)? {
        if let filterDate {
            let day = park.schedule(on: filterDate)
            guard day.isScheduleKnown else {
                return (String(localized: "Opening hours unknown"), .gray)
            }
            guard let start = day.windows.map(\.startMinute).min(),
                  let last = day.windows.max(by: { $0.endMinute < $1.endMinute })
            else {
                if day.isExpectedOpen { return (String(localized: "Probably open"), .yellow) }
                return (ParkFormatting.closedText(day), .red)
            }
            let dateText = filterDate.formatted(.dateTime.month(.abbreviated).day())
            let from = ParkFormatting.time(start)
            let to = ParkFormatting.end(last)
            return (String(localized: "Open \(dateText) · \(from)–\(to)"), .green)
        }

        let detail = park.openStatusDetail(at: now)
        switch detail.status {
        case .openToday:
            guard let window = detail.window else { return (String(localized: "Open today"), .green) }
            let to = ParkFormatting.end(window)
            if detail.windowHasStarted == true {
                return (String(localized: "Open until \(to)"), .green)
            }
            let from = ParkFormatting.time(window.startMinute)
            return (String(localized: "Opens \(from)–\(to)"), .yellow)
        case .opensTomorrow:
            return (String(localized: "Opens tomorrow"), .yellow)
        case .closed:
            let today = park.schedule(on: now)
            // A labelled closure ("Closed · Wind") keeps its reason; otherwise name the day it opens again.
            if !today.notices.contains(where: { $0.kind == ParkExceptionKind.closed && !($0.label ?? "").isEmpty }),
               let next = nextOpening(for: park, now: now) {
                if next.isApproximate {
                    let month = next.day.monthText
                    return (String(localized: "Reopens around \(month)"), .red)
                }
                let date = next.day.displayText
                return (String(localized: "Reopens on \(date)"), .red)
            }
            return (ParkFormatting.closedText(today), .red)
        case .unknown:
            return (String(localized: "Opening hours unknown"), .gray)
        }
    }
}

enum ParkOriginBadge {
    static func text(for entry: ParkEntry?) -> String? {
        guard let entry else { return nil }
        if entry.hasNewerBundled { return String(localized: "Update available") }
        switch entry.origin {
        case .bundled, .ota: return nil
        case .custom: return String(localized: "Custom")
        case .edited: return String(localized: "Edited")
        }
    }
}

/// Park detail wired to the shared favorites and park store; used from the Parks tab and the session page.
struct ParkDetailContainer: View {
    let park: Park
    /// The date picked in the Parks "Open" filter; the detail adds a card for that day.
    var plannedDate: Date?
    /// Set when the detail is pushed in the detail column beside the list.
    var isBesideList = false
    @State private var favorites = ParkFavorites.shared
    @State private var store = ParkStore.shared

    var body: some View {
        let entry = store.entry(id: park.id)
        ParkDetailView(
            park: entry?.park ?? park,
            entry: entry,
            isFavorite: favorites.contains(park.id),
            plannedDate: plannedDate,
            isBesideList: isBesideList,
            onToggleFavorite: { favorites.toggle(park.id) }
        )
    }
}
