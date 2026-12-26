import Foundation
import Testing
@testable import RpplCore

@Suite("SkyPainter")
struct SkyPainterTests {
    private static let layout = SkyLayout(width: 200, height: 160, horizon: 60, headerBottom: 50, footerTop: 110)
    private static let scenes: [SkyScene] = [
        SkyScene(sunAltitude: 55, windKmh: 10, seed: 3),
        SkyScene(sunAltitude: 30, cloud: 0.5, windKmh: 30, seed: 4),
        SkyScene(sunAltitude: 5, sunX: 0.9, cloud: 0.3, seed: 5),
        SkyScene(sunAltitude: 25, cloud: 1, rain: 0.8, windKmh: 25, seed: 6),
        SkyScene(sunAltitude: 15, cloud: 0.9, snow: 0.7, seed: 7),
        SkyScene(sunAltitude: 20, cloud: 0.5, fog: 0.9, seed: 8),
        SkyScene(sunAltitude: 20, rain: 0.6, hasThunder: true, windKmh: 40, seed: 9),
        SkyScene(sunAltitude: -14, cloud: 0.2, seed: 10)
    ]

    private func luminance(_ painting: SkyPainting, x: Int, y: Int) -> Float {
        let index = (y * painting.width + x) * 4
        return relativeLuminance(SIMD3(
            Float(painting.rgba[index]), Float(painting.rgba[index + 1]), Float(painting.rgba[index + 2])
        ))
    }

    /// Share of the pixels on which white text has less contrast than 4.5.
    private func unreadableShare(_ painting: SkyPainting, rows: Range<Int>, columns: Range<Int>) -> Double {
        let contrasts = rows.flatMap { y in columns.map { 1.05 / (luminance(painting, x: $0, y: y) + 0.05) } }
        return Double(contrasts.filter { $0 < 4.5 }.count) / Double(contrasts.count)
    }

    @Test(arguments: scenes) func whiteTextIsReadableInEveryWeather(_ scene: SkyScene) {
        let painting = SkyPainter.paint(scene, layout: Self.layout, scale: 1)
        #expect(painting.width == 200 && painting.height == 160 && painting.rgba.count == 200 * 160 * 4)
        #expect(unreadableShare(painting, rows: 0..<50, columns: 0..<120) < 0.05)
        #expect(unreadableShare(painting, rows: 110..<160, columns: 0..<200) < 0.05)
    }

    @Test func sameSessionSamePicture() {
        let scene = Self.scenes[3]
        #expect(SkyPainter.paint(scene, layout: Self.layout) == SkyPainter.paint(scene, layout: Self.layout))
        var other = scene
        other.seed += 1
        #expect(SkyPainter.paint(scene, layout: Self.layout) != SkyPainter.paint(other, layout: Self.layout))
    }

    @Test func sunStaysBrightBesideTheText() {
        let painting = SkyPainter.paint(SkyScene(sunAltitude: 23, sunX: 0.8), layout: Self.layout, scale: 1)
        // Halfway the sky: 60 - 60 * 0.76 / 2.
        #expect(luminance(painting, x: 160, y: 37) > 0.7)
    }

    /// The flat background for Increased Contrast and Reduce Transparency.
    @Test(arguments: scenes) func deepWaterAloneCarriesWhiteText(_ scene: SkyScene) throws {
        let deep = try #require(SkyPainter.gradient(scene).last)
        #expect(1.05 / (relativeLuminance(SIMD3<Float>(deep * 255)) + 0.05) >= 7)
    }

    @Test func lineStandsOutFromTheWater() {
        #expect(SkyPainter.paint(Self.scenes[0], layout: Self.layout).lineTone == .light)
        #expect(SkyPainter.paint(Self.scenes[2], layout: Self.layout).lineTone == .warm)
        #expect(SkyPainter.paint(Self.scenes[5], layout: Self.layout).lineTone == .dark)
    }

    @Test func gradientRunsFromSkyToWater() {
        let colors = SkyPainter.gradient(Self.scenes[0])
        #expect(colors.count == 4)
        #expect(colors[2].x > colors[0].x && colors[2].x > colors[3].x)
    }

    @Test(arguments: [0.0, 1, 5_000]) func survivesOddLayouts(_ horizon: Double) {
        let layout = SkyLayout(width: 40, height: 30, horizon: horizon, headerBottom: horizon, footerTop: horizon)
        #expect(SkyPainter.paint(Self.scenes[6], layout: layout, scale: 1).rgba.count == 40 * 30 * 4)
    }
}
