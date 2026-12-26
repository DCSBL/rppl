import Foundation

/// The line a session rode most: one closed lap, each point the median of every pass near it, turned so its long
/// side lies level and north is at the back.
public struct AverageLap: Equatable, Sendable {
    /// Meters around the middle of the lap: x to the right, y away from the viewer. The last point connects to the first.
    public let points: [SIMD2<Double>]

    private static let pointCount = 120
    private static let minimumLapMeters = 300.0
    private static let maximumLapMeters = 1_800.0
    /// A lap ends this close to where it started.
    private static let closingMeters = 25.0
    /// Passes further from the line than this are something else (a swim back, a cut across).
    private static let passMeters = 28.0
    private static let metersPerDegree = 111_320.0

    /// Nil when no track has a full lap.
    public init?(tracks: [[MapCoordinate]]) {
        guard let origin = tracks.first(where: { !$0.isEmpty })?.first else { return nil }
        let scale = SIMD2(Self.metersPerDegree * cos(origin.latitude * .pi / 180), Self.metersPerDegree)
        let paths = tracks.map { track in
            track.map { SIMD2($0.longitude - origin.longitude, $0.latitude - origin.latitude) * scale }
        }
        guard let lap = Self.cleanestLap(paths) else { return nil }
        var line = Self.smoothed(Self.resampled(closed: lap))
        let samples = paths.flatMap(Self.densified)
        for _ in 0..<3 {
            line = Self.smoothed(Self.medianLine(near: line, samples: samples))
        }
        points = Self.leveled(line)
    }

    /// The lap lying flat on water, seen from a low viewpoint: the far side is shorter than the near side.
    /// Both axes run 0...1: x from left to right, y from the far edge to the near edge.
    public var onWater: [SIMD2<Double>] {
        let depths = points.map(\.y)
        guard let near = depths.min(), let far = depths.max(), far > near else { return [] }
        /// How much shorter a stretch at the far edge looks than the same stretch at the near edge.
        let foreshortening = 1.55
        let eye = (far - near) / (foreshortening - 1)
        let projected = points.map { SIMD2($0.x, 1) / (eye + $0.y - near) }
        let xs = projected.map(\.x), ys = projected.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let back = ys.min(), let front = ys.max(), right > left else { return [] }
        return projected.map { ($0 - SIMD2(left, back)) / SIMD2(right - left, front - back) }
    }

    /// The stretch of one track that comes back closest to where it began.
    private static func cleanestLap(_ tracks: [[SIMD2<Double>]]) -> [SIMD2<Double>]? {
        var best: (gap: Double, lap: ArraySlice<SIMD2<Double>>)?
        for track in tracks where track.count > 8 {
            let travelled = distances(track)
            for start in stride(from: 0, to: track.count, by: 3) {
                var maximumMeters = maximumLapMeters
                for end in start..<track.count {
                    let length = travelled[end] - travelled[start]
                    if length < minimumLapMeters { continue }
                    if length > maximumMeters { break }
                    let gap = distance(track[start], track[end])
                    // Back at the start: one lap, not two.
                    if gap < closingMeters { maximumMeters = min(maximumMeters, length + 2 * closingMeters) }
                    if gap < (best?.gap ?? closingMeters) {
                        best = (gap, track[start..<end])
                    }
                }
            }
        }
        return best.map { Array($0.lap) }
    }

    private static func medianLine(near line: [SIMD2<Double>], samples: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var near = Array(repeating: [SIMD2<Double>](), count: line.count)
        for sample in samples {
            var nearest = (index: 0, distance: Double.infinity)
            for (index, point) in line.enumerated() {
                let distance = distance(point, sample)
                if distance < nearest.distance { nearest = (index, distance) }
            }
            guard nearest.distance < passMeters else { continue }
            for offset in -1...1 {
                near[(nearest.index + offset + line.count) % line.count].append(sample)
            }
        }
        return zip(line, near).map { point, passes in
            passes.count > 4 ? SIMD2(median(passes.map(\.x)), median(passes.map(\.y))) : point
        }
    }

    /// Points at most 5 m apart, so slow and fast passes count about the same.
    private static func densified(_ track: [SIMD2<Double>]) -> [SIMD2<Double>] {
        zip(track, track.dropFirst()).flatMap { from, to in
            let steps = max(1, min(20, Int(distance(from, to) / 5)))
            return (0..<steps).map { from + (to - from) * (Double($0) / Double(steps)) }
        }
    }

    private static func resampled(closed lap: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let ring = lap + [lap[0]]
        let travelled = distances(ring)
        var segment = 1
        return (0..<pointCount).map { step in
            let target = travelled[ring.count - 1] * Double(step) / Double(pointCount)
            while segment < ring.count - 1, travelled[segment] < target { segment += 1 }
            let length = travelled[segment] - travelled[segment - 1]
            let fraction = length > 0 ? (target - travelled[segment - 1]) / length : 0
            return ring[segment - 1] + (ring[segment] - ring[segment - 1]) * fraction
        }
    }

    private static func smoothed(_ line: [SIMD2<Double>]) -> [SIMD2<Double>] {
        line.indices.map { index in
            var sum = SIMD2<Double>()
            for offset in -2...2 { sum += line[(index + offset + line.count) % line.count] }
            return sum / 5
        }
    }

    private static func leveled(_ line: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let middle = line.reduce(SIMD2<Double>(), +) / Double(line.count)
        let centered = line.map { $0 - middle }
        // Direction of the long side, within a quarter turn of east: north stays at the back.
        let angle = 0.5 * atan2(
            2 * centered.reduce(0) { $0 + $1.x * $1.y },
            centered.reduce(0) { $0 + $1.x * $1.x - $1.y * $1.y }
        )
        return centered.map { SIMD2($0.x * cos(angle) + $0.y * sin(angle), $0.y * cos(angle) - $0.x * sin(angle)) }
    }

    /// Meters travelled up to each point.
    private static func distances(_ track: [SIMD2<Double>]) -> [Double] {
        var travelled = [0.0]
        for (from, to) in zip(track, track.dropFirst()) {
            travelled.append(travelled[travelled.count - 1] + distance(from, to))
        }
        return travelled
    }

    private static func distance(_ from: SIMD2<Double>, _ to: SIMD2<Double>) -> Double {
        hypot(from.x - to.x, from.y - to.y)
    }

    private static func median(_ values: [Double]) -> Double {
        values.sorted()[values.count / 2]
    }
}
