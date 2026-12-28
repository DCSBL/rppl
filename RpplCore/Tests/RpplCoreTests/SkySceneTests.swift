import Foundation
import Testing
@testable import RpplCore

@Suite("SkyScene")
struct SkySceneTests {
    private func scene(at iso: String = "2026-07-01T14:00:00Z", _ weather: SessionWeather) throws -> SkyScene {
        let start = try Date(iso, strategy: .iso8601)
        return SkyScene(startedAt: start, endedAt: start.addingTimeInterval(7_200), latitude: 52, longitude: 5, weather: weather)
    }

    private func weather(mm: Double? = nil, cloud: Double? = nil, code: String? = nil, visibility: Double? = nil) -> SessionWeather {
        SessionWeather(
            temperatureCelsius: 20, humidityPercent: 60, windSpeedKmh: 14,
            precipitationMmPerHour: mm, cloudCoverPercent: cloud, conditionCode: code, visibilityMeters: visibility
        )
    }

    @Test func showsOnlyWhatWasMeasured() throws {
        let unknown = try scene(weather())
        #expect(unknown.cloud == 0 && unknown.rain == 0 && unknown.snow == 0 && unknown.fog == 0 && !unknown.hasThunder)
        #expect(unknown.windKmh == 14)
        #expect(try scene(weather(cloud: 35)).cloud == 0.35)
        #expect(try scene(weather(cloud: 140)).cloud == 1)
    }

    @Test func rainComesWithClouds() throws {
        let wet = try scene(weather(mm: 0.5))
        #expect(wet.rain > 0.5 && wet.cloud > 0.7)
        #expect(try scene(weather(mm: 0.5, cloud: 10)).cloud == 0.6)
        #expect(try scene(weather(mm: 0.05)).rain == 0)
    }

    @Test func readsTheCondition() throws {
        #expect(try scene(weather(code: "foggy")).fog > 0.5)
        #expect(try scene(weather(code: "haze")).fog > 0)
        #expect(try scene(weather(code: "isolatedThunderstorms")).hasThunder)
        let snow = try scene(weather(mm: 1, code: "heavySnow"))
        #expect(snow.snow > 0.5 && snow.rain == 0)
        // Rain by name, without an amount.
        let heavy = try scene(weather(mm: 0, code: "heavyRain")), drizzle = try scene(weather(code: "drizzle"))
        #expect(heavy.rain > drizzle.rain && drizzle.rain > 0 && drizzle.cloud > 0.5)
        #expect(try scene(weather(code: "somethingNew")) == scene(weather()))
    }

    @Test func fogIsAsThickAsTheVisibilityTells() throws {
        func fog(_ meters: Double, code: String? = "cloudy") throws -> Double {
            try scene(weather(code: code, visibility: meters)).fog
        }
        #expect(try fog(20_000) == 0 && fog(10_000) == 0 && fog(50) == 1 && fog(0) == 1)
        #expect(try abs(fog(1_000) - 0.5) < 0.01 && fog(200) > 0.8)
        // The name says there was fog, even when the visibility of the hour is better.
        #expect(try fog(8_000, code: "foggy") == 0.5)
        // Some light comes through: the fog itself is part of the cover.
        #expect(try scene(weather(cloud: 100, visibility: 50)).cloud < 0.7)
    }

    @Test func onlyPoorVisibilityIsWorthShowing() {
        #expect(weather(visibility: 80).poorVisibilityMeters == 80)
        #expect(weather(visibility: 12_000).poorVisibilityMeters == nil && weather().poorVisibilityMeters == nil)
    }

    @Test func sunFollowsTheDay() throws {
        let morning = try scene(at: "2026-07-01T07:00:00Z", weather())
        let evening = try scene(at: "2026-07-01T17:00:00Z", weather())
        #expect((90...130).contains(morning.sunAzimuth))
        #expect((260...300).contains(evening.sunAzimuth))
        #expect(evening.sunAltitude < 25)
        #expect(morning.seed != evening.seed)
    }

    @Test func onlyMissingWeatherIsFilledIn() {
        let past = SessionWeather(
            temperatureCelsius: 9, humidityPercent: 90, windSpeedKmh: 40, windDirectionDegrees: 200,
            precipitationMmPerHour: 2, cloudCoverPercent: 100, conditionCode: "rain", visibilityMeters: 900
        )
        let measured = weather(mm: 0, cloud: 20)
        let filled = measured.filled(from: past)
        #expect(!measured.isComplete && filled.isComplete)
        #expect(filled.temperatureCelsius == 20 && filled.windSpeedKmh == 14 && filled.precipitationMmPerHour == 0 && filled.cloudCoverPercent == 20)
        #expect(filled.windDirectionDegrees == 200 && filled.conditionCode == "rain" && filled.visibilityMeters == 900)
    }

    @Test func weatherWithoutSkyFieldsStillDecodes() throws {
        let old = Data(#"{"temperatureCelsius":18,"humidityPercent":70}"#.utf8)
        let decoded = try JSONDecoder().decode(SessionWeather.self, from: old)
        #expect(decoded.cloudCoverPercent == nil && decoded.conditionCode == nil && decoded.visibilityMeters == nil)
        let full = weather(cloud: 40, code: "partlyCloudy", visibility: 9_000)
        #expect(try JSONDecoder().decode(SessionWeather.self, from: JSONEncoder().encode(full)) == full)
    }
}
