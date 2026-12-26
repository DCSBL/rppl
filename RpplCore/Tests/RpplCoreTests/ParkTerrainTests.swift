import Testing
@testable import RpplCore

@Suite("ParkTerrain")
struct ParkTerrainTests {
    private static let side = 96
    private static let water: [UInt8] = [150, 205, 240, 255]
    private static let land: [UInt8] = [240, 236, 225, 255]

    /// `paint` gives the RGBA of a column and row.
    private func image(_ paint: (Int, Int) -> [UInt8]) -> [UInt8] {
        (0..<Self.side * Self.side).flatMap { paint($0 % Self.side, $0 / Self.side) }
    }

    private func pixel(_ terrain: ParkTerrain, _ column: Int, _ row: Int) -> [UInt8] {
        let start = (row * terrain.side + column) * 4
        return Array(terrain.rgba[start..<start + 3])
    }

    /// A lake on the right half of a 192 m square, trees at the top left, a white dock at (70, 30).
    private func terrain() throws -> ParkTerrain {
        let map = image { column, row in
            // The lake's name on the map must not turn into an island.
            (50..<54).contains(column) && (70..<73).contains(row) ? [90, 90, 90, 255] : column >= 40 ? Self.water : Self.land
        }
        let photo = image { column, row in
            if (68..<73).contains(column), (28..<33).contains(row) { return [235, 235, 235, 255] }
            if column >= 40 { return [30, 45, 50, 255] }
            if row < 40 { return (column / 3 + row / 3) % 2 == 0 ? [15, 30, 12, 255] : [70, 105, 55, 255] }
            return [150, 160, 120, 255]
        }
        return try #require(ParkTerrain(photo: photo, map: map, side: Self.side, sideMeters: 192))
    }

    @Test func readsWaterFromTheMap() throws {
        let terrain = try terrain()
        #expect(pixel(terrain, 80, 80)[0] > 250)
        #expect(pixel(terrain, 52, 71)[0] > 250)
        #expect(pixel(terrain, 20, 80)[0] == 0)
    }

    @Test func leavesObstaclesAsTheyAre() throws {
        #expect(pixel(try terrain(), 70, 30)[0] < 10)
    }

    @Test func treesHaveHeightAndGrassHasNot() throws {
        let terrain = try terrain()
        #expect(pixel(terrain, 18, 18)[1] > 60)
        #expect(pixel(terrain, 18, 80)[1] == 0)
        #expect(pixel(terrain, 80, 80)[1] == 0)
    }

    @Test func measuresTheDistanceToTheShore() throws {
        let terrain = try terrain()
        // 10 pixels of 2 m into the lake, of the 60 m that count.
        #expect(abs(Int(pixel(terrain, 49, 50)[2]) - 85) <= 5)
        #expect(pixel(terrain, 90, 50)[2] == 255)
        #expect(pixel(terrain, 20, 50)[2] == 0)
    }

    @Test func needsTwoImagesOfTheSameSquare() {
        #expect(ParkTerrain(photo: [1, 2, 3, 255], map: [], side: 1, sideMeters: 10) == nil)
        #expect(ParkTerrain(photo: [], map: [], side: 0, sideMeters: 10) == nil)
    }
}
