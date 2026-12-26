import Foundation
import Testing
@testable import RpplCore

@Suite("SkyScene")
struct SkySceneTests {
    private func scene(at iso: String = "2026-07-01T14:00:00Z", _ weather: SessionWeather) throws -> SkyScene {
        let start = try Date(iso, strategy: .iso8601)
        return SkyScene(startedAt: start, endedAt: start.addingTimeInterval(7_200), latitude: 52, longitude: 5, weather: weather)
    }

    private func weather(mm: Double? = nil, cloud: Double? = nil, code: String? = nil) -> SessionWeather {
        SessionWeather(
            temperatureCelsius: 20, humidityPercent: 60, windSpeedKmh: 14,
            precipitationMmPerHour: mm, cloudCoverPercent: cloud, conditionCode: code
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
        #expect(try scene(weather(code: "somethingNew")) == scene(weather()))
    }

    @Test func sunMovesAcrossThePictureDuringTheDay() throws {
        let morning = try scene(at: "2026-07-01T07:00:00Z", weather())
        let evening = try scene(at: "2026-07-01T17:00:00Z", weather())
        #expect(morning.sunX < evening.sunX)
        #expect((0.5...0.95).contains(morning.sunX) && (0.5...0.95).contains(evening.sunX))
        #expect(evening.sunAltitude < 25)
        #expect(morning.seed != evening.seed)
    }

    @Test func weatherWithoutSkyFieldsStillDecodes() throws {
        let old = Data(#"{"temperatureCelsius":18,"humidityPercent":70}"#.utf8)
        let decoded = try JSONDecoder().decode(SessionWeather.self, from: old)
        #expect(decoded.cloudCoverPercent == nil && decoded.conditionCode == nil)
        let full = weather(cloud: 40, code: "partlyCloudy")
        #expect(try JSONDecoder().decode(SessionWeather.self, from: JSONEncoder().encode(full)) == full)
    }
}
