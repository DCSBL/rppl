import Foundation
import Testing
@testable import RpplCore

@Suite("AverageLap")
struct AverageLapTests {
    /// An oval of 300 x 120 m, `turn` radians from east, ridden `laps` times and `offset` meters outside the line.
    private func oval(laps: Double, turn: Double = 0, offset: Double = 0) -> [MapCoordinate] {
        (0...Int(laps * 80)).map { step in
            let angle = Double(step) / 80 * 2 * .pi
            let x = (150 + offset) * cos(angle), y = (60 + offset) * sin(angle)
            let east = x * cos(turn) - y * sin(turn), north = x * sin(turn) + y * cos(turn)
            return MapCoordinate(
                latitude: 52 + north / 111_320,
                longitude: 5 + east / (111_320 * cos(52 * Double.pi / 180))
            )
        }
    }

    /// Points in meters around 52 N, 5 E.
    private func meters(_ lap: AverageLap) -> [SIMD2<Double>] {
        lap.points.map { SIMD2(($0.longitude - 5) * cos(52 * Double.pi / 180), $0.latitude - 52) * 111_320 }
    }

    private func length(_ points: [SIMD2<Double>]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    @Test func liesInTheMiddleOfThePasses() throws {
        let tracks = [-8.0, 0, 8].map { oval(laps: 2.5, turn: 1.1, offset: $0) }
        let points = meters(try #require(AverageLap(tracks: tracks)))
        let middle = points.reduce(SIMD2<Double>(), +) / Double(points.count)
        #expect(hypot(middle.x, middle.y) < 6)
        let reach = points.map { hypot($0.x, $0.y) }
        #expect(abs(reach.max()! - 150) < 8)
        #expect(abs(reach.min()! - 60) < 8)
        // The far end lies in the direction the oval was turned.
        let end = points.max { hypot($0.x, $0.y) < hypot($1.x, $1.y) }!
        #expect(abs(tan(atan2(end.y, end.x)) - tan(1.1)) < 0.3)
    }

    @Test func isOneLapWhenASetHasMore() throws {
        let lap = try #require(AverageLap(tracks: [oval(laps: 3)]))
        #expect((600...720).contains(length(meters(lap))))
    }

    @Test func needsAFullLap() {
        #expect(AverageLap(tracks: []) == nil)
        #expect(AverageLap(tracks: [oval(laps: 0.6)]) == nil)
    }

    @Test(arguments: SessionFixture.names) func findsTheCableOfARealSession(_ name: String) throws {
        let fixture = try SessionFixture.load(name)
        let sets = SessionStatsBuilder.build(
            manifest: fixture.manifest, detections: fixture.recordedDetections, locations: fixture.locations, health: []
        ).sets
        let tracks = SetLocationFilter.tracks(from: fixture.locations, sets: sets).map { $0.map(MapCoordinate.init) }
        #expect((400...1_100).contains(length(meters(try #require(AverageLap(tracks: tracks))))))
    }
}
