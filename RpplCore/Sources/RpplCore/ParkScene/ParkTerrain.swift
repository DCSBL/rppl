import Foundation

/// What the ground of an aerial photo is made of, worked out from the photo and the plain map of the same square.
public struct ParkTerrain: Equatable, Sendable {
    public let side: Int
    /// Per pixel, row by row from the north: water, tree height, distance to the shore (255 = 60 m or more), opaque.
    public let rgba: [UInt8]

    /// Distance from the shore that still counts, in metres.
    private static let shoreMeters: Float = 60
    /// A dry spot in the water smaller than this is a name on the map or a jetty, not an island.
    private static let holeSquareMeters = 340.0

    /// Both images are `side` by `side` RGBA pixels over the same `sideMeters` square. Nil when they are not.
    public init?(photo: [UInt8], map: [UInt8], side: Int, sideMeters: Double) {
        guard side > 0, photo.count == side * side * 4, map.count == photo.count else { return nil }
        self.side = side
        let metersPerPixel = sideMeters / Double(side)
        let count = side * side

        var luminance = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let pixel = index * 4
            luminance[index] = (0.3 * Float(photo[pixel]) + 0.59 * Float(photo[pixel + 1]) + 0.11 * Float(photo[pixel + 2])) / 255
        }
        var water = Self.mapWater(map, side: side)
        Self.fillHoles(&water, side: side, smallerThan: Int(Self.holeSquareMeters / (metersPerPixel * metersPerPixel)))

        // Docks, obstacles and boats stand out from the water around them; they stay what the photo shows.
        let depths = (0..<count).filter { water[$0] }.map { luminance[$0] }.sorted()
        let usual = depths.isEmpty ? 0 : depths[depths.count / 2]
        let soft = Self.blurred(luminance, side: side, radius: 1)
        let edges = Self.blurred(water.map { $0 ? 1 : 0 }, side: side, radius: 1)
        let shore = Self.distanceToLand(water, side: side)

        // Trees are the rough, dark parts of the land.
        let mean = Self.blurred(luminance, side: side, radius: 4)
        let square = Self.blurred(luminance.map { $0 * $0 }, side: side, radius: 4)
        var rough = [Float](repeating: 0, count: count)
        for index in 0..<count { rough[index] = max(0, square[index] - mean[index] * mean[index]).squareRoot() }
        rough = Self.blurred(rough, side: side, radius: 5)
        var trees = [Float](repeating: 0, count: count)
        for index in 0..<count where !water[index] {
            trees[index] = Self.ramp(rough[index], 0.035, 0.065) * Self.ramp(0.42 - mean[index], 0, 0.12)
        }
        trees = Self.blurred(trees, side: side, radius: 11)

        var pixels = [UInt8](repeating: 255, count: count * 4)
        for index in 0..<count {
            let wet = edges[index] * (1 - Self.ramp(luminance[index], usual + 0.10, usual + 0.18))
            let crown = Self.ramp(trees[index], 0.35, 0.8) * min(1, 0.45 + 1.4 * soft[index]) * (1 - edges[index])
            pixels[index * 4] = UInt8(wet * 255)
            pixels[index * 4 + 1] = UInt8(crown * 255)
            pixels[index * 4 + 2] = UInt8(min(1, shore[index] * Float(metersPerPixel) / Self.shoreMeters) * 255)
        }
        rgba = pixels
    }

    /// Apple's map paints all water the same light blue.
    private static func mapWater(_ map: [UInt8], side: Int) -> [Bool] {
        (0..<side * side).map { index in
            let red = Float(map[index * 4]), green = Float(map[index * 4 + 1]), blue = Float(map[index * 4 + 2])
            let low = min(red, green, blue), range = blue - low
            guard blue >= green, blue > red, blue >= 90, range >= blue * 0.1 else { return false }
            let hue = 240 + 60 * (red - green) / range
            return (190...250).contains(hue)
        }
    }

    private static func fillHoles(_ water: inout [Bool], side: Int, smallerThan limit: Int) {
        var seen = water
        for start in water.indices where !seen[start] {
            var patch = [start], next = 0
            seen[start] = true
            while next < patch.count {
                let index = patch[next], column = index % side
                next += 1
                for (neighbor, isInside) in [
                    (index - 1, column > 0), (index + 1, column < side - 1), (index - side, index >= side), (index + side, index + side < water.count),
                ] where isInside && !seen[neighbor] {
                    seen[neighbor] = true
                    patch.append(neighbor)
                }
            }
            if patch.count < limit { for index in patch { water[index] = true } }
        }
    }

    /// In pixels, close to the straight-line distance.
    private static func distanceToLand(_ water: [Bool], side: Int) -> [Float] {
        let diagonal = Float(2).squareRoot()
        var distance = water.map { $0 ? Float(side) : 0 }
        func relax(_ row: Int, _ column: Int, _ back: Int) {
            let index = row * side + column
            guard distance[index] > 0 else { return }
            if (0..<side).contains(column + back) { distance[index] = min(distance[index], distance[index + back] + 1) }
            guard (0..<side).contains(row + back) else { return }
            for step in -1...1 where (0..<side).contains(column + step) {
                distance[index] = min(distance[index], distance[index + back * side + step] + (step == 0 ? 1 : diagonal))
            }
        }
        for row in 0..<side { for column in 0..<side { relax(row, column, -1) } }
        for row in (0..<side).reversed() { for column in (0..<side).reversed() { relax(row, column, 1) } }
        return distance
    }

    private static func ramp(_ value: Float, _ from: Float, _ to: Float) -> Float {
        min(1, max(0, (value - from) / (to - from)))
    }

    /// Mean over a square of 2 * radius + 1 pixels; the edge repeats.
    private static func blurred(_ values: [Float], side: Int, radius: Int) -> [Float] {
        func pass(_ input: [Float]) -> [Float] {
            // Reads rows and writes columns, so two passes blur both ways.
            var output = [Float](repeating: 0, count: input.count)
            let width = Float(2 * radius + 1)
            for row in 0..<side {
                let start = row * side
                var sum: Float = 0
                for offset in -radius...radius { sum += input[start + min(side - 1, max(0, offset))] }
                for column in 0..<side {
                    output[column * side + row] = sum / width
                    sum += input[start + min(side - 1, column + radius + 1)] - input[start + max(0, column - radius)]
                }
            }
            return output
        }
        return pass(pass(values))
    }
}
