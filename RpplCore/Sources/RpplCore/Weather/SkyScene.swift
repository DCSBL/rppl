import Foundation

/// The sky over a session, from its own time, place and weather. What nobody measured is left out: without a
/// cloud cover the sky is clear unless it rained.
public struct SkyScene: Hashable, Sendable {
    /// Degrees above the horizon; negative after sunset.
    public var sunAltitude: Double
    /// Where the sun stands across the picture, 0 (left) to 1 (right).
    public var sunX: Double
    /// 0 (clear) to 1 (overcast).
    public var cloud: Double
    /// 0 (dry) to 1 (pouring).
    public var rain: Double
    public var snow: Double
    public var fog: Double
    public var hasThunder: Bool
    public var windKmh: Double
    /// Same session, same clouds and ripples.
    public var seed: UInt32

    public init(
        sunAltitude: Double,
        sunX: Double = 0.7,
        cloud: Double = 0,
        rain: Double = 0,
        snow: Double = 0,
        fog: Double = 0,
        hasThunder: Bool = false,
        windKmh: Double = 0,
        seed: UInt32 = 1
    ) {
        self.sunAltitude = sunAltitude
        self.sunX = sunX
        self.cloud = cloud
        self.rain = rain
        self.snow = snow
        self.fog = fog
        self.hasThunder = hasThunder
        self.windKmh = windKmh
        self.seed = seed
    }

    /// The sky halfway a session.
    public init(startedAt: Date, endedAt: Date, latitude: Double, longitude: Double, weather: SessionWeather) {
        let middle = startedAt.addingTimeInterval(endedAt.timeIntervalSince(startedAt) / 2)
        let sun = SolarPosition(date: middle, latitude: latitude, longitude: longitude)
        let condition = weather.conditionCode?.lowercased() ?? ""
        let has = { (words: [String]) in words.contains { condition.contains($0) } }

        let millimeters = weather.precipitationMmPerHour ?? 0
        let isSnow = has(["snow", "flurries", "blizzard", "wintrymix", "sleet"])
        let wetness = millimeters > 0.1 ? min(1, 0.2 + millimeters * 0.8) : 0
        let hasThunder = has(["thunder", "strongstorms", "hurricane", "tropicalstorm"])
        // Rain does not fall from a clear sky.
        let cover = weather.cloudCoverPercent.map { min(1, max(0, $0 / 100)) }
        self.init(
            sunAltitude: sun.altitudeDegrees,
            // Morning sun left of the evening sun, always right of the text.
            sunX: 0.52 + 0.41 * min(1, max(0, (sun.azimuthDegrees - 80) / 200)),
            cloud: wetness > 0 || hasThunder ? max(cover ?? 0.8, 0.6) : cover ?? 0,
            rain: isSnow ? 0 : wetness,
            snow: isSnow ? max(0.3, wetness) : 0,
            fog: has(["fog"]) ? 0.9 : has(["haze", "smok"]) ? 0.4 : 0,
            hasThunder: hasThunder,
            windKmh: weather.windSpeedKmh ?? 0,
            seed: UInt32(truncatingIfNeeded: Int(middle.timeIntervalSince1970 / 60)) % 9_973
        )
    }
}
