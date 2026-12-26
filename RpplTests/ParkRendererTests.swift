import CoreGraphics
import RpplCore
import SwiftUI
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
            terrain: try #require(renderer.texture(terrain, side: Self.side))
        )
    }

    private func frame(_ sky: SkyScene) async throws -> ParkFrame {
        let cable = ParkCable(points: [(-0.0016, 0.0006), (0.0016, 0.0006), (0.0016, -0.0006), (-0.0016, -0.0006)].map {
            ParkCablePoint(lat: 52 + $0.1, lon: 5 + $0.0)
        })
        let park = ParkScene(place: ParkCoordinate(lat: 52, lon: 5), cables: [cable])
        return await ParkFrames.draw(ParkFrameRequest(park: park, sky: sky, size: Self.size, zones: Self.zones), on: try ground())
    }

    /// Linear red, green and blue at a point of the picture.
    private func colors(_ frame: ParkFrame) throws -> (Double, Double) -> SIMD3<Double> {
        let image = try #require(frame.image)
        let data = try #require(image.dataProvider?.data as Data?)
        #expect(image.width == 740 && image.height == 640)
        return { x, y in
            let start = Int(y * 2) * image.bytesPerRow + Int(x * 2) * 4
            func linear(_ offset: Int) -> Double { pow(Double(data[start + offset]) / 255, 2.2) }
            return SIMD3(linear(0), linear(1), linear(2))
        }
    }

    @Test(arguments: [
        SkyScene(sunAltitude: 40, cloud: 0.1, seed: 3),
        SkyScene(sunAltitude: 5, sunAzimuth: 280, cloud: 0.4, seed: 4),
        SkyScene(sunAltitude: 20, cloud: 0.9, snow: 1, seed: 5),
        SkyScene(sunAltitude: 20, cloud: 0.8, fog: 0.9, seed: 6),
        SkyScene(sunAltitude: 20, cloud: 1, rain: 1, hasThunder: true, windKmh: 40, seed: 7),
    ]) func staysDarkEnoughBehindWhiteText(_ sky: SkyScene) async throws {
        let color = try colors(try await frame(sky))
        for y in stride(from: 2.0, to: Self.size.y, by: 5) where y < Self.zones.headerBottom || y > Self.zones.footerTop {
            for x in stride(from: 2.0, to: Self.size.x, by: 7) {
                let luminance = (color(x, y) * SIMD3(0.2126, 0.7152, 0.0722)).sum()
                #expect(1.05 / (luminance + 0.05) >= 4.4, "at \(x), \(y)")
            }
        }
    }

    @Test func drawsWaterWhereTheCableHangs() async throws {
        let frame = try await frame(SkyScene(sunAltitude: 40, cloud: 0.1, seed: 3))
        let color = try colors(frame)
        let middle = frame.camera.project(SIMD3(0, 0, 0)).point
        let water = color(middle.x, middle.y)
        #expect(water.z > water.x * 1.5)
    }
}

// TEMP: prints pictures in the CI log, removed before review.
@MainActor
struct ParkPreviewDump {
    @Test func dump() async throws {
        let place = ParkCoordinate(lat: 51.9795, lon: 4.5766)
        let park = try #require(ParkCatalog.loadApp().first { $0.id == "project7-rotterdam" })
        let scene = ParkScene(place: place, cables: park.cables ?? [])
        let skies = [
            SkyScene(sunAltitude: 28, sunAzimuth: 215, cloud: 0.1, windKmh: 12, seed: 3),
            SkyScene(sunAltitude: 20, sunAzimuth: 200, cloud: 0.9, snow: 0.8, windKmh: 10, seed: 9),
            SkyScene(sunAltitude: 5, sunAzimuth: 285, cloud: 0.8, rain: 0.7, windKmh: 25, seed: 5),
        ]
        for (index, sky) in skies.enumerated() {
            let request = ParkFrameRequest(park: scene, sky: sky, size: SIMD2(370, 320), zones: ParkTextZones(headerBottom: 92, footerTop: 242))
            let frame = await ParkFrames.shared.still(request)
            Issue.record("PARKDUMP image \(index) \(frame.image != nil)")
            let view = Canvas { context, size in
                if let image = frame.image { context.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: size)) }
                frame.overlay.draw(in: context, hasGround: frame.image != nil)
            }.frame(width: 370, height: 320).background(.gray)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1.5
            let data = try #require(renderer.uiImage?.jpegData(compressionQuality: 0.6))
            let text = data.base64EncodedString()
            for (part, start) in stride(from: 0, to: text.count, by: 3000).enumerated() {
                let from = text.index(text.startIndex, offsetBy: start), to = text.index(from, offsetBy: 3000, limitedBy: text.endIndex) ?? text.endIndex
                Issue.record("PARKDUMP \(index) \(part) \(text[from..<to])")
            }
        }
    }
}
