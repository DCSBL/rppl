import Foundation

/// Where a photographed park is water, coarse enough to keep in memory next to its pictures.
public struct ParkWater: Hashable, Sendable {
    private let isWet: [Bool]
    private let side: Int
    private let meters: Double

    private static let step = 4

    /// `terrain` is `side` by `side` RGBA pixels with the water in red, north up, for `meters` by `meters` around the
    /// middle of the park.
    public init(terrain: [UInt8], side: Int, meters: Double) {
        let cells = side / Self.step
        isWet = (0..<cells * cells).map { cell in
            terrain[(cell / cells * side + cell % cells) * Self.step * 4] > 127
        }
        self.side = cells
        self.meters = meters
    }

    /// Dry outside the photo.
    public func contains(_ point: SIMD2<Double>) -> Bool {
        let column = Int(((point.x / meters + 0.5) * Double(side)).rounded(.down))
        let row = Int(((0.5 - point.y / meters) * Double(side)).rounded(.down))
        guard (0..<side).contains(column), (0..<side).contains(row) else { return false }
        return isWet[row * side + column]
    }
}
