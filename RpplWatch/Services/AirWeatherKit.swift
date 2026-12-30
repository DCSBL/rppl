import CoreLocation
import Foundation
import HealthKit
import RpplCore
import WeatherKit

/// WeatherKit current conditions mapped to HealthKit workout weather metadata.
enum AirWeatherKit {
    static let maxHorizontalAccuracyMeters: CLLocationAccuracy = 5_000
    static let fetchTimeout: TimeInterval = 8

    static func isUsable(_ location: CLLocation) -> Bool {
        location.horizontalAccuracy >= 0 && location.horizontalAccuracy < maxHorizontalAccuracyMeters
    }

    /// Rate-limited: one WeatherKit call per location per hour (`WeatherFetchThrottle`). A session
    /// starting at the same spot within that hour reuses the previous snapshot instead of calling again.
    static func fetch(location: CLLocation) async -> AirWeatherSnapshot? {
        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        guard await Gate.shared.reserve(latitude: lat, longitude: lon) else {
            return await Gate.shared.cached(latitude: lat, longitude: lon)
        }
        do {
            let snapshot = try await Deadline.run(fetchTimeout, label: "weatherKit") {
                let current = try await WeatherService.shared.weather(for: location).currentWeather
                return AirWeatherSnapshot(current: current)
            }
            await Gate.shared.store(snapshot, latitude: lat, longitude: lon)
            return snapshot
        } catch is CancellationError {
            return nil
        } catch is Deadline.Expired {
            WakeLog.debug(.workout, "WeatherKit timed out")
            return nil
        } catch {
            WakeLog.error(.workout, "WeatherKit: \(error.localizedDescription)")
            return nil
        }
    }

    private actor Gate {
        static let shared = Gate()
        private var throttle = WeatherFetchThrottle()
        private var snapshots: [String: AirWeatherSnapshot] = [:]

        /// True when the caller may hit the network; records the attempt up front.
        func reserve(latitude: Double, longitude: Double) -> Bool {
            guard throttle.canFetch(latitude: latitude, longitude: longitude) else { return false }
            throttle.recordAttempt(latitude: latitude, longitude: longitude)
            return true
        }

        func cached(latitude: Double, longitude: Double) -> AirWeatherSnapshot? {
            snapshots[WeatherFetchThrottle.key(latitude: latitude, longitude: longitude)]
        }

        func store(_ snapshot: AirWeatherSnapshot, latitude: Double, longitude: Double) {
            snapshots[WeatherFetchThrottle.key(latitude: latitude, longitude: longitude)] = snapshot
        }
    }
}

struct AirWeatherSnapshot: Sendable {
    var celsius: Double
    var humidityPercent: Double
    var windSpeedKmh: Double
    var windDirectionDegrees: Double
    var precipitationMmPerHour: Double
    var cloudCoverPercent: Double
    var conditionCode: String
    var visibilityMeters: Double?
    var condition: HKWeatherCondition

    init(current: CurrentWeather) {
        celsius = current.temperature.converted(to: .celsius).value
        humidityPercent = current.humidity * 100
        windSpeedKmh = current.wind.speed.converted(to: .kilometersPerHour).value
        windDirectionDegrees = current.wind.direction.converted(to: .degrees).value
        // WeatherKit models precipitation rate on the speed dimension (length/time) and has no
        // native mm/h unit, so convert by hand from the m/s base value.
        precipitationMmPerHour = current.precipitationIntensity.converted(to: .metersPerSecond).value * 3_600_000
        cloudCoverPercent = current.cloudCover * 100
        conditionCode = current.condition.rawValue
        let visibility = current.visibility.converted(to: .meters).value
        visibilityMeters = FogEstimate.visibilityMeters(
            reported: visibility > 0 ? visibility : nil,
            temperatureCelsius: celsius,
            dewPointCelsius: current.dewPoint.converted(to: .celsius).value,
            humidityPercent: humidityPercent,
            lowCloudPercent: current.cloudCoverByAltitude.low * 100,
            windSpeedKmh: windSpeedKmh
        )
        condition = current.condition.healthKitWeatherCondition
    }

    var sessionWeather: SessionWeather {
        SessionWeather(
            temperatureCelsius: celsius,
            humidityPercent: humidityPercent,
            windSpeedKmh: windSpeedKmh,
            windDirectionDegrees: windDirectionDegrees,
            precipitationMmPerHour: precipitationMmPerHour,
            cloudCoverPercent: cloudCoverPercent,
            conditionCode: conditionCode,
            visibilityMeters: visibilityMeters
        )
    }

    var healthKitMetadata: [String: Any] {
        [
            HKMetadataKeyWeatherTemperature: HKQuantity(unit: .degreeCelsius(), doubleValue: celsius),
            HKMetadataKeyWeatherHumidity: HKQuantity(unit: .percent(), doubleValue: humidityPercent),
            HKMetadataKeyWeatherCondition: NSNumber(value: condition.rawValue),
        ]
    }
}

extension WeatherCondition {
    var healthKitWeatherCondition: HKWeatherCondition {
        switch self {
        case .clear, .hot:
            return .clear
        case .mostlyClear, .frigid:
            return .fair
        case .partlyCloudy:
            return .partlyCloudy
        case .mostlyCloudy:
            return .mostlyCloudy
        case .cloudy:
            return .cloudy
        case .foggy:
            return .foggy
        case .haze:
            return .haze
        case .windy:
            return .windy
        case .breezy:
            return .blustery
        case .smoky:
            return .smoky
        case .blowingDust:
            return .dust
        case .blizzard, .snow, .blowingSnow, .flurries, .sunFlurries, .heavySnow:
            return .snow
        case .hail:
            return .hail
        case .sleet:
            return .sleet
        case .wintryMix:
            return .mixedSnowAndSleet
        case .freezingDrizzle:
            return .freezingDrizzle
        case .freezingRain:
            return .freezingRain
        case .drizzle:
            return .drizzle
        case .rain, .heavyRain, .sunShowers:
            return .showers
        case .thunderstorms, .isolatedThunderstorms, .scatteredThunderstorms, .strongStorms:
            return .thunderstorms
        case .tropicalStorm:
            return .tropicalStorm
        case .hurricane:
            return .hurricane
        @unknown default:
            return .none
        }
    }
}
