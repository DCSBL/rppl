import Foundation

/// A cable park in metres around `center`: x to the east, y to the north, z up.
public struct ParkScene: Hashable, Sendable {
    /// Middle of the aerial photo, or of the cable without one.
    public let center: ParkCoordinate
    /// The session's average lap; empty without one.
    public let lap: [SIMD2<Double>]
    /// Where the cable bends; empty when nobody traced it.
    public let cable: [SIMD2<Double>]
    public let towers: [ParkTower]
    /// The towers of the other cables on the photo.
    public let otherCables: [[ParkTower]]
    /// Whether `center` is the middle of an aerial photo; without one the land is drawn.
    public let hasPhoto: Bool
    /// Whether the view has to show the other cables too, as on a park's own page; a session's view is about its lap.
    public let fitsAllCables: Bool

    /// A cable further than this from the lap belongs to another lake.
    private static let lapReachMeters = 400.0
    /// The same without a lap: the pin of a park can stand at its gate, on the other side of the lake.
    private static let placeReachMeters = 1_500.0
    /// The other cables of a park this close to the middle of the photo stand on it.
    private static let photoHalfMeters = 420.0
    /// The edge of a photo, for the park page: cables right up to it still show.
    private static let photoEdgeMeters = 450.0
    /// A photo further than this from the biggest cable is not the park's.
    private static let photoSearchMeters = 600.0
    /// Same as in scripts/park-photos.py: the cable has to be about in the middle of a photo.
    private static let photoReachMeters = 100.0

    /// `photos` are the middles of the aerial photos there are.
    public init(place: ParkCoordinate, cables: [ParkCable] = [], lap: AverageLap? = nil, photos: [ParkCoordinate] = [], fitsAllCables: Bool = false) {
        self.fitsAllCables = fitsAllCables
        let anchor = lap.map { Self.middle($0.points.map { ParkCoordinate(lat: $0.latitude, lon: $0.longitude) }) } ?? place
        let traced = cables.compactMap { cable -> [ParkCoordinate]? in
            guard let points = cable.points, points.count >= 2 else { return nil }
            return points.map(\.coordinate)
        }
        let reach = lap == nil ? Self.placeReachMeters : Self.lapReachMeters
        let near = traced.filter { Self.distance(Self.middle($0), anchor) < reach }
        // With a lap: the cable it was ridden on. Without: the big one.
        let line = lap == nil
            ? near.max { $0.count < $1.count }
            : near.min { Self.distance(Self.middle($0), anchor) < Self.distance(Self.middle($1), anchor) }
        let middle = line.map(Self.middle) ?? place
        let own = photos.min { Self.distance($0, middle) < Self.distance($1, middle) }
            .flatMap { Self.distance($0, middle) <= Self.photoReachMeters ? $0 : nil }
        // A park page shows all cables: use the photo that has most of them on it, not the one of the biggest cable.
        let photo = (fitsAllCables ? Self.photoWithMostCables(photos, cables: near, line: line) : nil) ?? own
        let half = fitsAllCables ? Self.photoEdgeMeters : Self.photoHalfMeters
        let center = photo ?? middle
        hasPhoto = photo != nil
        self.center = center
        self.lap = lap?.points.map { Self.meters(lat: $0.latitude, lon: $0.longitude, from: center) } ?? []
        cable = line?.map { Self.meters(lat: $0.lat, lon: $0.lon, from: center) } ?? []
        towers = ParkTower.towers(at: cable)
        // Drawn land has only the water around the one cable.
        otherCables = photo == nil ? [] : traced.filter { $0 != line }.compactMap { other in
            let points = other.map { Self.meters(lat: $0.lat, lon: $0.lon, from: center) }
            return points.allSatisfy { max(abs($0.x), abs($0.y)) < half } ? ParkTower.towers(at: points) : nil
        }
    }

    /// Everything a picture of the park has to show.
    public var landmarks: [SIMD3<Double>] {
        let shown = fitsAllCables ? towers + otherCables.flatMap { $0 } : towers
        let marks = lap.map { SIMD3($0, 0) } + shown.flatMap { [$0.wheel, $0.top] }
        return marks.isEmpty ? Self.circle.map { SIMD3($0, 0) } : marks
    }

    /// What drawn water has to lie around: the cable, else the lap (at most 48 points of it), else a circle.
    public var waterline: [SIMD2<Double>] {
        guard cable.isEmpty else { return cable }
        guard lap.count > 2 else { return Self.circle }
        return stride(from: 0, to: lap.count, by: (lap.count + 47) / 48).map { lap[$0] }
    }

    /// Picks the drawn land: the same for every session within about a kilometre.
    public var landSeed: UInt32 {
        UInt32(truncatingIfNeeded: Int((center.lat * 100).rounded()) &* 73_856 &+ Int((center.lon * 100).rounded()) &* 19_349)
    }

    private static let circle = (0..<12).map { SIMD2(120 * sin(Double($0) * .pi / 6), 120 * cos(Double($0) * .pi / 6)) }

    private static let metersPerDegree = 111_320.0

    private static func meters(lat: Double, lon: Double, from center: ParkCoordinate) -> SIMD2<Double> {
        SIMD2((lon - center.lon) * cos(center.lat * .pi / 180), lat - center.lat) * metersPerDegree
    }

    /// The photo that holds the biggest cable and the most others; of equal ones the tightest. Nil without one.
    private static func photoWithMostCables(
        _ photos: [ParkCoordinate], cables: [[ParkCoordinate]], line: [ParkCoordinate]?
    ) -> ParkCoordinate? {
        guard let line else { return nil }
        let middle = Self.middle(line)
        func reach(_ cable: [ParkCoordinate], from photo: ParkCoordinate) -> Double {
            cable.map { point -> Double in
                let gap = meters(lat: point.lat, lon: point.lon, from: photo)
                return max(abs(gap.x), abs(gap.y))
            }.max() ?? 0
        }
        var best: (photo: ParkCoordinate, score: SIMD2<Double>)?
        for photo in photos where distance(photo, middle) <= photoSearchMeters {
            let inside = cables.filter { reach($0, from: photo) < photoEdgeMeters }
            guard inside.contains(line) else { continue }
            // Most cables first, then the tightest fit.
            let score = SIMD2(Double(inside.count), -(inside.map { reach($0, from: photo) }.max() ?? 0))
            if let current = best, score.x < current.score.x || (score.x == current.score.x && score.y <= current.score.y) {
                continue
            }
            best = (photo, score)
        }
        return best?.photo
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
    /// Only the towers of a 2.0 cable have one, instead of the leaning mast and its boom.
    public let frame: ParkTowerFrame?

    /// Taller than life: nobody measured the towers, and at true height they vanish on a card.
    public static let height = 26.0
    public static let cableHeight = 18.0
    /// From wheel to foot, seen from above: the median of 134 reviewed towers.
    private static let arm = 16.3

    init(wheel: SIMD2<Double>, outward: SIMD2<Double>) {
        func at(_ out: Double, _ height: Double) -> SIMD3<Double> { SIMD3(wheel + outward * out, height) }
        let jointHeight = Self.cableHeight + 2
        self.wheel = at(0, Self.cableHeight)
        foot = at(Self.arm, 0)
        top = at(Self.arm * 0.38, Self.height)
        joint = at(Self.arm * (1 - 0.62 * jointHeight / Self.height), jointHeight)
        tip = at(0, Self.cableHeight + 1)
        frame = nil
    }

    /// A tower of a 2.0 cable: the wheel sits right on top of it.
    init(frameUnder wheel: SIMD2<Double>, outward: SIMD2<Double>) {
        self.wheel = SIMD3(wheel, Self.cableHeight)
        foot = SIMD3(wheel, 0)
        top = self.wheel
        joint = self.wheel
        tip = self.wheel
        frame = ParkTowerFrame(wheel: wheel, outward: outward)
    }

    /// A tower pulls its bend outward, so it stands on the bisector of the two cable stretches. That is within 5° of
    /// the towers riders marked by hand. A cable with two points is a 2.0.
    static func towers(at cable: [SIMD2<Double>]) -> [ParkTower] {
        cable.indices.map { index in
            let wheel = cable[index]
            let before = unit(wheel - cable[(index + cable.count - 1) % cable.count])
            let after = unit(wheel - cable[(index + 1) % cable.count])
            let outward = unit(before + after)
            return cable.count == 2 ? ParkTower(frameUnder: wheel, outward: outward) : ParkTower(wheel: wheel, outward: outward)
        }
    }

    private static func unit(_ vector: SIMD2<Double>) -> SIMD2<Double> {
        let length = hypot(vector.x, vector.y)
        return length > 0 ? vector / length : SIMD2(0, 1)
    }
}

/// The tower of a 2.0 cable: two ladders stand as an A across the cable.
public struct ParkTowerFrame: Hashable, Sendable {
    /// Where the ladders stand, and where the crossbar holds them.
    public let feet: [SIMD3<Double>]
    public let crossbar: [SIMD3<Double>]

    init(wheel: SIMD2<Double>, outward: SIMD2<Double>) {
        let across = SIMD2(-outward.y, outward.x) * 4.0, part = 0.35
        feet = [-1.0, 1].map { SIMD3(wheel + across * $0, 0) }
        crossbar = [-1.0, 1].map { SIMD3(wheel + across * $0 * (1 - part), ParkTower.cableHeight * part) }
    }
}
