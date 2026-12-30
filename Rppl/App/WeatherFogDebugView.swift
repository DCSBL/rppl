import CoreLocation
import RpplCore
import SwiftUI
import WeatherKit

/// Debug-tools-only screen: asks WeatherKit for everything it has about one park and moment (hours
/// around it, plus the current conditions when the moment is now), so we can see whether anything
/// besides `visibility` says "fog" when Apple's headline weather does not. Dew point close to the
/// air temperature with high humidity is the classic fog sign, so that spread is shown per hour.
struct WeatherFogDebugView: View {
    @State private var store = ParkStore.shared
    @State private var parkID = "wetnwild-alphen"
    @State private var moment = Date(timeIntervalSince1970: 1_761_915_600) // 2026-10-31 13:00 UTC
    @State private var hoursAround = 3
    @State private var report = ""
    @State private var isLoading = false

    private var parks: [Park] {
        store.entries.map(\.park).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                Picker(selection: $parkID) {
                    ForEach(parks) { park in Text(verbatim: park.name).tag(park.id) }
                } label: { Text(verbatim: "Park") }
                DatePicker(selection: $moment) { Text(verbatim: "Moment") }
                Stepper(value: $hoursAround, in: 1...12) { Text(verbatim: "Hours either side: \(hoursAround)") }
                Button {
                    Task { await fetch() }
                } label: {
                    if isLoading { ProgressView() } else { Text(verbatim: "Fetch WeatherKit, Open-Meteo and METAR") }
                }
                .disabled(isLoading || parks.isEmpty)
            } footer: {
                Text(verbatim: "Defaults to Wet'n Wild Alphen on 31 October 2026 at 13:00 UTC, the foggy session. Always hits the network.")
            }
            if !report.isEmpty {
                Section {
                    Text(verbatim: report)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                } header: {
                    Text(verbatim: "Result")
                } footer: {
                    ShareLink(item: report) { Label { Text(verbatim: "Share as text") } icon: { Image(systemName: "square.and.arrow.up") } }
                }
            }
        }
        .navigationTitle(Text(verbatim: "Debug fog weather"))
        .task { if store.entries.isEmpty { store.reload() } }
    }

    private func fetch() async {
        guard let park = parks.first(where: { $0.id == parkID }) else { return }
        isLoading = true
        defer { isLoading = false }
        let location = CLLocation(latitude: park.location.lat, longitude: park.location.lon)
        let start = moment.addingTimeInterval(-Double(hoursAround) * 3_600)
        let end = moment.addingTimeInterval(Double(hoursAround) * 3_600)
        var out = "\(park.name) · \(park.location.lat), \(park.location.lon)\nmoment \(Self.stamp(moment)) UTC\n"
        do {
            let hours = try await WeatherService.shared.weather(for: location, including: .hourly(startDate: start, endDate: end))
            out += "\nHOURLY (\(hours.forecast.count) hours)\n"
            for hour in hours.forecast { out += Self.line(for: hour) }
            out += "\nMetadata: \(hours.metadata.date) expires \(hours.metadata.expirationDate)\n"
        } catch {
            out += "\nHourly failed: \(error)\n"
        }
        if abs(moment.timeIntervalSinceNow) < 7_200 {
            do {
                let current = try await WeatherService.shared.weather(for: location, including: .current)
                out += "\nCURRENT\n\(Self.describe(current))\n"
            } catch {
                out += "\nCurrent failed: \(error)\n"
            }
        }
        out += await ExternalWeatherDebug.report(lat: park.location.lat, lon: park.location.lon, around: moment, hours: hoursAround)
        report = out
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
    }

    private static func line(for hour: HourWeather) -> String {
        let temp = hour.temperature.converted(to: .celsius).value
        let dew = hour.dewPoint.converted(to: .celsius).value
        let vis = hour.visibility.converted(to: .meters).value
        return """
        \(stamp(hour.date)) \(hour.condition.rawValue) daylight=\(hour.isDaylight)
          vis \(Int(vis)) m · T \(f(temp)) · dew \(f(dew)) · spread \(f(temp - dew)) · RH \(Int(hour.humidity * 100))%
          cloud \(Int(hour.cloudCover * 100))% (low \(Int(hour.cloudCoverByAltitude.low * 100)) mid \(Int(hour.cloudCoverByAltitude.medium * 100)) high \(Int(hour.cloudCoverByAltitude.high * 100)))
          wind \(f(hour.wind.speed.converted(to: .kilometersPerHour).value)) km/h gust \(f(hour.wind.gust?.converted(to: .kilometersPerHour).value ?? .nan)) dir \(Int(hour.wind.direction.converted(to: .degrees).value))°
          precip \(hour.precipitation) \(f(hour.precipitationAmount.converted(to: .millimeters).value)) mm, chance \(Int(hour.precipitationChance * 100))%
          pressure \(f(hour.pressure.converted(to: .hectopascals).value)) hPa \(hour.pressureTrend) · feels \(f(hour.apparentTemperature.converted(to: .celsius).value)) · UV \(hour.uvIndex.value)
          fogHint \(fogHint(spread: temp - dew, humidity: hour.humidity, visibility: vis))

        """
    }

    private static func describe(_ now: CurrentWeather) -> String {
        let temp = now.temperature.converted(to: .celsius).value
        let dew = now.dewPoint.converted(to: .celsius).value
        let vis = now.visibility.converted(to: .meters).value
        return "\(now.condition.rawValue) vis \(Int(vis)) m · T \(f(temp)) · dew \(f(dew)) · spread \(f(temp - dew)) · RH \(Int(now.humidity * 100))% · cloud \(Int(now.cloudCover * 100))% · wind \(f(now.wind.speed.converted(to: .kilometersPerHour).value)) km/h"
    }

    /// Own rule of thumb, not Apple's: air within 1.5 °C of its dew point and nearly saturated.
    private static func fogHint(spread: Double, humidity: Double, visibility: Double) -> String {
        let saturated = spread <= 1.5 && humidity >= 0.9
        switch (saturated, visibility < 1_000) {
        case (true, true): return "fog (both agree)"
        case (true, false): return "LIKELY FOG by dew point, visibility says clear"
        case (false, true): return "low visibility only"
        default: return "no"
        }
    }

    private static func f(_ value: Double) -> String { value.isNaN ? "-" : String(format: "%.1f", value) }
}
