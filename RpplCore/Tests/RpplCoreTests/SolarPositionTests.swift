import Foundation
import Testing
@testable import RpplCore

@Suite("SolarPosition")
struct SolarPositionTests {
    private func sun(_ iso: String) throws -> SolarPosition {
        SolarPosition(date: try Date(iso, strategy: .iso8601), latitude: 52.37, longitude: 4.9)
    }

    @Test func standsHighestInTheSouthAroundSolarNoon() throws {
        let summer = try sun("2026-06-21T11:42:00Z")
        #expect(abs(summer.altitudeDegrees - 61.1) < 0.3)
        #expect(abs(summer.azimuthDegrees - 180) < 2)
        let winter = try sun("2026-12-21T11:39:00Z")
        #expect(abs(winter.altitudeDegrees - 14.2) < 0.3)
    }

    @Test func risesInTheEastAndSetsInTheWest() throws {
        // Equinox: up around 5:45 UTC, down around 17:50 UTC in Amsterdam.
        let morning = try sun("2026-03-20T07:00:00Z")
        #expect((85...125).contains(morning.azimuthDegrees) && morning.altitudeDegrees > 5)
        let evening = try sun("2026-03-20T16:30:00Z")
        #expect((235...275).contains(evening.azimuthDegrees) && evening.altitudeDegrees > 5)
        #expect(try sun("2026-03-20T19:00:00Z").altitudeDegrees < 0)
    }
}
