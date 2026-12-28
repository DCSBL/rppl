import Foundation

/// The sky over a session, from its own time, place and weather. What nobody measured is left out: without a
/// cloud cover the sky is clear unless it rained.
public struct SkyScene: Hashable, Sendable {
    /// Degrees above the horizon; negative after sunset.
    public var sunAltitude: Double
    /// Degrees clockwise from north.
    public var sunAzimuth: Double
    /// 0 (clear) to 1 (overcast).
    public var cloud: Double
    /// 0 (dry) to 1 (pouring).
    public var rain: Double
    public var snow: Double
    public var fog: Double
    public var hasThunder: Bool
    public var windKmh: Double
    /// Where the wind comes from, degrees clockwise from north.
    public var windFrom: Double
    /// Same session, same view, clouds and ripples.
    public var seed: UInt32

    public init(
        sunAltitude: Double,
        sunAzimuth: Double = 200,
        cloud: Double = 0,
        rain: Double = 0,
        snow: Double = 0,
        fog: Double = 0,
        hasThunder: Bool = false,
        windKmh: Double = 0,
        windFrom: Double = 225,
        seed: UInt32 = 1
    ) {
        self.sunAltitude = sunAltitude
        self.sunAzimuth = sunAzimuth
        self.cloud = cloud
        self.rain = rain
        self.snow = snow
        self.fog = fog
        self.hasThunder = hasThunder
        self.windKmh = windKmh
        self.windFrom = windFrom
        self.seed = seed
    }

    /// After dusk a moon lights the park.
    var hasMoon: Bool { sunAltitude < -4 }

    /// The sky halfway a session.
    public init(startedAt: Date, endedAt: Date, latitude: Double, longitude: Double, weather: SessionWeather) {
        let middle = startedAt.addingTimeInterval(endedAt.timeIntervalSince(startedAt) / 2)
        let sun = SolarPosition(date: middle, latitude: latitude, longitude: longitude)
        let condition = weather.conditionCode?.lowercased() ?? ""
        let has = { (words: [String]) in words.contains { condition.contains($0) } }

        let millimeters = weather.precipitationMmPerHour ?? 0
        let isSnow = has(["snow", "flurries", "blizzard", "wintrymix", "sleet"])
        // Rain by name only, when no amount came with it.
        let named = has(["heavyrain"]) ? 0.8 : has(["drizzle"]) ? 0.3 : has(["rain", "showers", "hail"]) ? 0.5 : 0
        let wetness = millimeters > 0.1 ? min(1, 0.2 + millimeters * 0.8) : named
        let hasThunder = has(["thunder", "strongstorms", "hurricane", "tropicalstorm"])
        // Rain does not fall from a clear sky.
        let cover = weather.cloudCoverPercent.map { min(1, max(0, $0 / 100)) }
        // How far you could see tells how thick the fog was; its name alone only that there was some.
        let namedFog = has(["fog"]) ? 0.9 : has(["haze", "smok"]) ? 0.4 : 0
        let fog = weather.visibilityMeters.map { max(Self.fog(visibilityMeters: $0), min(namedFog, 0.5)) } ?? namedFog
        self.init(
            sunAltitude: sun.altitudeDegrees,
            sunAzimuth: sun.azimuthDegrees,
            // Nor does the sun shine through thick fog.
            cloud: max(min(1, fog * 1.25), wetness > 0 || hasThunder ? max(cover ?? 0.8, 0.6) : cover ?? 0),
            rain: isSnow ? 0 : wetness,
            snow: isSnow ? max(0.3, wetness) : 0,
            fog: fog,
            hasThunder: hasThunder,
            windKmh: weather.windSpeedKmh ?? 0,
            windFrom: weather.windDirectionDegrees ?? 225,
            seed: UInt32(truncatingIfNeeded: Int(middle.timeIntervalSince1970 / 60)) % 9_973
        )
    }

    /// None from 10 km, half at 1 km (where it is called fog), all of it at 100 m.
    private static func fog(visibilityMeters: Double) -> Double {
        min(1, max(0, (4 - log10(max(visibilityMeters, 1))) / 2))
    }
}
