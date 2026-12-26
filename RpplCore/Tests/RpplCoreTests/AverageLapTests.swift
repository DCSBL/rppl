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

    private func size(_ lap: AverageLap) -> SIMD2<Double> {
        let xs = lap.points.map(\.x), ys = lap.points.map(\.y)
        return SIMD2(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
    }

    @Test func liesInTheMiddleOfThePassesWithItsLongSideLevel() throws {
        let tracks = [-8.0, 0, 8].map { oval(laps: 2.5, turn: 1.1, offset: $0) }
        let lap = try #require(AverageLap(tracks: tracks))
        let size = size(lap)
        #expect(abs(size.x - 300) < 12)
        #expect(abs(size.y - 120) < 12)
    }

    @Test func isOneLapWhenASetHasMore() throws {
        let lap = try #require(AverageLap(tracks: [oval(laps: 3)]))
        var length = 0.0
        for (from, to) in zip(lap.points, lap.points.dropFirst()) { length += hypot(to.x - from.x, to.y - from.y) }
        #expect((600...720).contains(length))
    }

    @Test func needsAFullLap() {
        #expect(AverageLap(tracks: []) == nil)
        #expect(AverageLap(tracks: [oval(laps: 0.6)]) == nil)
    }

    @Test func liesOnTheWaterWithAShorterFarSide() throws {
        let points = try #require(AverageLap(tracks: [oval(laps: 1.2)])).onWater
        #expect(points.map(\.x).min() == 0 && points.map(\.x).max() == 1)
        #expect(points.map(\.y).min() == 0 && points.map(\.y).max() == 1)
        // The widest point of an oval seen from above is halfway; from the side it moves toward the viewer's edge.
        let widest = try #require(points.max { $0.x < $1.x })
        #expect(widest.y < 0.5)
    }

    @Test(arguments: SessionFixture.names) func findsTheCableOfARealSession(_ name: String) throws {
        let fixture = try SessionFixture.load(name)
        let sets = SessionStatsBuilder.build(
            manifest: fixture.manifest, detections: fixture.recordedDetections, locations: fixture.locations, health: []
        ).sets
        let tracks = SetLocationFilter.tracks(from: fixture.locations, sets: sets).map { $0.map(MapCoordinate.init) }
        let size = size(try #require(AverageLap(tracks: tracks)))
        #expect((150...500).contains(size.x))
        #expect((40...250).contains(size.y))
    }
}
