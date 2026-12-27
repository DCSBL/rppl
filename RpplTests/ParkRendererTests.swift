import CoreGraphics
import Foundation
import RpplCore
import Testing
@testable import Rppl

/// The shader is compiled on the phone, so only a run finds a mistake in it.
@MainActor
struct ParkRendererTests {
    private static let side = 256
    private static let size = SIMD2(370.0, 320.0)
    private static let zones = ParkTextZones(headerBottom: 92, footerTop: 242)

    /// Water in the middle 500 m of the photo, grass around it.
    private func ground() throws -> ParkGround {
        let renderer = try #require(ParkRenderer.shared)
        var photo: [UInt8] = [], terrain: [UInt8] = []
        for index in 0..<Self.side * Self.side {
            let isWater = max(abs(index % Self.side - 128), abs(index / Self.side - 128)) < 71
            photo += isWater ? [40, 60, 60, 255] : [120, 140, 80, 255]
            terrain += isWater ? [255, 0, 200, 255] : [0, 0, 0, 255]
        }
        return ParkGround(
            photo: try #require(renderer.texture(photo, side: Self.side)),
            terrain: try #require(renderer.texture(terrain, side: Self.side)),
            around: try #require(renderer.texture(photo, side: Self.side))
        )
    }

    private struct Frame {
        let camera: ParkCamera
        let image: CGImage?
    }

    private func frame(_ park: ParkScene, _ sky: SkyScene, on ground: ParkGround, hasPark: Bool = true) async -> Frame {
        let request = ParkRequest(park: park, sky: sky, size: Self.size, zones: Self.zones, hasPark: hasPark)
        return Frame(camera: request.camera, image: await request.image(on: ground, scale: 2))
    }

    /// The ground alone without `hasPark`: flakes and drops pass over the text, but faintly.
    private func frame(_ sky: SkyScene, hasPark: Bool = true) async throws -> Frame {
        let cable = ParkCable(points: [(-0.0016, 0.0006), (0.0016, 0.0006), (0.0016, -0.0006), (-0.0016, -0.0006)].map {
            ParkCablePoint(lat: 52 + $0.1, lon: 5 + $0.0)
        })
        let park = ParkScene(place: ParkCoordinate(lat: 52, lon: 5), cables: [cable])
        return await frame(park, sky, on: try ground(), hasPark: hasPark)
    }

    /// Linear red, green and blue at a point of the picture.
    private func colors(_ frame: Frame) throws -> (Double, Double) -> SIMD3<Double> {
        let image = try #require(frame.image)
        let data = try #require(image.dataProvider?.data as Data?)
        #expect(image.width == 740 && image.height == 640)
        return { x, y in
            let start = Int(y * 2) * image.bytesPerRow + Int(x * 2) * 4
            func linear(_ offset: Int) -> Double { pow(Double(data[start + offset]) / 255, 2.2) }
            return SIMD3(linear(2), linear(1), linear(0))
        }
    }

    @Test(arguments: [
        SkyScene(sunAltitude: 40, cloud: 0.1, seed: 3),
        SkyScene(sunAltitude: 5, sunAzimuth: 280, cloud: 0.4, seed: 4),
        SkyScene(sunAltitude: 20, cloud: 0.9, snow: 1, seed: 5),
        SkyScene(sunAltitude: 20, cloud: 0.8, fog: 0.9, seed: 6),
        SkyScene(sunAltitude: 20, cloud: 1, rain: 1, hasThunder: true, windKmh: 40, seed: 7),
    ]) func staysDarkEnoughBehindWhiteText(_ sky: SkyScene) async throws {
        let color = try colors(try await frame(sky, hasPark: false))
        for y in stride(from: 2.0, to: Self.size.y, by: 5) where y < Self.zones.headerBottom || y > Self.zones.footerTop {
            for x in stride(from: 2.0, to: Self.size.x, by: 7) {
                let luminance = (color(x, y) * SIMD3(0.2126, 0.7152, 0.0722)).sum()
                #expect(1.05 / (luminance + 0.05) >= 4.4, "at \(x), \(y)")
            }
        }
    }

    @Test func drawsALakeWithoutAPhoto() async throws {
        let park = ParkScene(place: ParkCoordinate(lat: 48, lon: 11))
        let ground = try #require(await ParkPhotos.shared.ground(for: park))
        let sky = SkyScene(sunAltitude: 40, cloud: 0.1, seed: 3)
        let frame = await frame(park, sky, on: ground)
        let color = try colors(frame)
        func shown(at x: Double, _ y: Double) -> SIMD3<Double> {
            let point = frame.camera.project(SIMD3(x, y, 0)).point
            return color(point.x, point.y)
        }
        let water = shown(at: 0, 0)
        #expect(water.z > water.x * 1.5)
        // From above the shore is at most 106 m from the line, so somewhere at the edges of the picture is land.
        let row = stride(from: 4.0, to: Self.size.x, by: 6).map { color($0, Self.zones.headerBottom + 8) }
        #expect(row.contains { $0.y > $0.z * 1.2 })
    }

    @Test func drawsWaterWhereTheCableHangs() async throws {
        let frame = try await frame(SkyScene(sunAltitude: 40, cloud: 0.1, seed: 3))
        let color = try colors(frame)
        let middle = frame.camera.project(SIMD3(0, 0, 0)).point
        let water = color(middle.x, middle.y)
        #expect(water.z > water.x * 1.5)
    }
}
