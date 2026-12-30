import Testing
@testable import RpplCore

@Suite("FogEstimate")
struct FogEstimateTests {
    private func visibility(reported: Double? = 9_811, spread: Double = 0.8, rh: Double = 95, low: Double = 84, wind: Double = 4.6) -> Double? {
        FogEstimate.visibilityMeters(
            reported: reported, temperatureCelsius: 8.8, dewPointCelsius: 8.8 - spread,
            humidityPercent: rh, lowCloudPercent: low, windSpeedKmh: wind
        )
    }

    @Test func foggyAirOverridesAnOptimisticVisibility() {
        #expect(visibility() == 1_000)
        #expect(visibility(reported: nil) == 1_000)
    }

    @Test func neverImprovesOnWhatWasReported() {
        #expect(visibility(reported: 300) == 300)
    }

    @Test func leavesClearAirAlone() {
        #expect(visibility(spread: 2.8) == 9_811)
        #expect(visibility(rh: 80) == 9_811)
        #expect(visibility(low: 12) == 9_811)
        #expect(visibility(wind: 20) == 9_811)
    }

    @Test func recheckKeepsTheWorseVisibility() {
        let stored = SessionWeather(temperatureCelsius: 8.8, humidityPercent: 95, visibilityMeters: 9_811)
        let found = SessionWeather(temperatureCelsius: 8.8, humidityPercent: 95, visibilityMeters: 1_000)
        #expect(stored.mayHideFog)
        #expect(stored.withWorseVisibility(from: found).visibilityMeters == 1_000)
        #expect(found.withWorseVisibility(from: stored).visibilityMeters == 1_000)
        #expect(!found.mayHideFog)
    }
}
