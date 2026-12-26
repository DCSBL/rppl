import Foundation

/// A cable park in metres around `center`: x to the east, y to the north, z up.
public struct ParkScene: Hashable, Sendable {
    /// Middle of the aerial photo. The same for every session at a park with a traced cable.
    public let center: ParkCoordinate
    /// The session's average lap; empty without one.
    public let lap: [SIMD2<Double>]
    /// Where the cable bends; empty when nobody traced it.
    public let cable: [SIMD2<Double>]
    public let towers: [ParkTower]
    /// Where the aerial photo comes from; nil shows the plain colour. Always nil without a traced cable: `center` is then
    /// close to where the rider was, and that never leaves the phone.
    public let photo: ParkPhotoSource?

    /// A cable further than this from the session belongs to another lake.
    private static let cableReachMeters = 400.0

    public init(place: ParkCoordinate, cables: [ParkCable] = [], lap: AverageLap? = nil, photo: ParkPhotoSource? = nil) {
        let anchor = lap.map { Self.middle($0.points.map { ParkCoordinate(lat: $0.latitude, lon: $0.longitude) }) } ?? place
        let traced = cables.compactMap { cable -> [ParkCoordinate]? in
            guard let points = cable.points, points.count >= 2 else { return nil }
            let line = points.map(\.coordinate)
            return Self.distance(Self.middle(line), anchor) < Self.cableReachMeters ? line : nil
        }
        // With a lap: the cable it was ridden on. Without: the big one.
        let line = lap == nil
            ? traced.max { $0.count < $1.count }
            : traced.min { Self.distance(Self.middle($0), anchor) < Self.distance(Self.middle($1), anchor) }
        // Without a cable every session has a slightly different middle; about 100 m steps let them share a photo.
        let center = line.map(Self.middle)
            ?? ParkCoordinate(lat: (place.lat * 1_000).rounded() / 1_000, lon: (place.lon * 1_000).rounded() / 1_000)
        self.center = center
        self.photo = line == nil ? nil : photo
        self.lap = lap?.points.map { Self.meters(lat: $0.latitude, lon: $0.longitude, from: center) } ?? []
        cable = line?.map { Self.meters(lat: $0.lat, lon: $0.lon, from: center) } ?? []
        towers = ParkTower.towers(at: cable)
    }

    /// Everything a picture of the park has to show.
    public var landmarks: [SIMD3<Double>] {
        let marks = lap.map { SIMD3($0, 0) } + towers.flatMap { [$0.wheel, $0.top] }
        guard marks.isEmpty else { return marks }
        return (0..<12).map { SIMD3(120 * sin(Double($0) * .pi / 6), 120 * cos(Double($0) * .pi / 6), 0) }
    }

    private static let metersPerDegree = 111_320.0

    private static func meters(lat: Double, lon: Double, from center: ParkCoordinate) -> SIMD2<Double> {
        SIMD2((lon - center.lon) * cos(center.lat * .pi / 180), lat - center.lat) * metersPerDegree
    }

    private static func middle(_ line: [ParkCoordinate]) -> ParkCoordinate {
        ParkCoordinate(
            lat: line.map(\.lat).reduce(0, +) / Double(line.count),
            lon: line.map(\.lon).reduce(0, +) / Double(line.count)
        )
    }

    private static func distance(_ from: ParkCoordinate, _ to: ParkCoordinate) -> Double {
        let gap = meters(lat: to.lat, lon: to.lon, from: from)
        return hypot(gap.x, gap.y)
    }
}

/// One tower: a lattice mast on the outside of the loop that leans in, a boom hung from its top, and the wheel the
/// cable runs around at the end of the boom. A traced cable point is the wheel.
public struct ParkTower: Hashable, Sendable {
    public let wheel: SIMD3<Double>
    public let foot: SIMD3<Double>
    public let top: SIMD3<Double>
    /// Where the boom leaves the mast, and its free end above the wheel.
    public let joint: SIMD3<Double>
    public let tip: SIMD3<Double>
    /// Where the stay wires reach the ground.
    public let stays: [SIMD3<Double>]

    /// Taller than life: nobody measured the towers, and at true height they vanish on a card.
    public static let height = 26.0
    public static let cableHeight = 18.0
    /// From wheel to foot, seen from above: the median of 134 reviewed towers.
    private static let arm = 16.3

    init(wheel: SIMD2<Double>, outward: SIMD2<Double>) {
        func at(_ out: Double, _ height: Double, aside: Double = 0) -> SIMD3<Double> {
            SIMD3(wheel + outward * out + SIMD2(-outward.y, outward.x) * aside, height)
        }
        let jointHeight = Self.cableHeight + 2
        self.wheel = at(0, Self.cableHeight)
        foot = at(Self.arm, 0)
        top = at(Self.arm * 0.38, Self.height)
        joint = at(Self.arm * (1 - 0.62 * jointHeight / Self.height), jointHeight)
        tip = at(0, Self.cableHeight + 1)
        stays = [at(Self.arm + 20, 0, aside: 10), at(Self.arm + 20, 0, aside: -10)]
    }

    /// A tower pulls its bend outward, so it stands on the bisector of the two cable stretches. That is within 5° of
    /// the towers riders marked by hand.
    static func towers(at cable: [SIMD2<Double>]) -> [ParkTower] {
        cable.indices.map { index in
            let wheel = cable[index]
            let before = unit(wheel - cable[(index + cable.count - 1) % cable.count])
            let after = unit(wheel - cable[(index + 1) % cable.count])
            return ParkTower(wheel: wheel, outward: unit(before + after))
        }
    }

    private static func unit(_ vector: SIMD2<Double>) -> SIMD2<Double> {
        let length = hypot(vector.x, vector.y)
        return length > 0 ? vector / length : SIMD2(0, 1)
    }
}
