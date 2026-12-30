import Foundation

/// WeatherKit's visibility is a model value and misses local fog: on 31 October 2026 it said 10–18 km
/// while the park could barely see 200 m. The air itself gave it away: temperature and dew point
/// less than a degree apart, near-saturated, low cloud and almost no wind. This turns that pattern into
/// a visibility of its own, and never makes the view better than what was reported.
public enum FogEstimate {
    /// What we assume you can see when the air says fog.
    public static let foggyVisibilityMeters = 1_000.0

    public static func visibilityMeters(
        reported: Double?,
        temperatureCelsius: Double,
        dewPointCelsius: Double,
        humidityPercent: Double,
        lowCloudPercent: Double,
        windSpeedKmh: Double
    ) -> Double? {
        let saturated = temperatureCelsius - dewPointCelsius <= 1.2 && humidityPercent >= 92
        let calmAndLow = lowCloudPercent >= 75 && windSpeedKmh <= 8
        guard saturated, calmAndLow else { return reported }
        return min(reported ?? foggyVisibilityMeters, foggyVisibilityMeters)
    }
}
