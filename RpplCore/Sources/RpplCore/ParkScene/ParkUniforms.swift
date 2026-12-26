import Foundation

/// Where text stands in a park picture, in points from its top. The park shows in between.
public struct ParkTextZones: Hashable, Sendable {
    public let headerBottom: Double
    public let footerTop: Double

    public init(headerBottom: Double, footerTop: Double) {
        self.headerBottom = headerBottom
        self.footerTop = footerTop
    }

    /// Room for lap and towers (minX, minY, maxX, maxY): clear of the text, with a strip for the sun above it.
    public func frame(width: Double) -> SIMD4<Double> {
        SIMD4(20, headerBottom + (footerTop - headerBottom) * 0.22, width - 20, footerTop - 10)
    }
}

/// What the ground shader (`ParkShader` in the app) reads, in its order.
public enum ParkUniforms {
    public static func values(
        camera: ParkCamera, sky: SkyScene, zones: ParkTextZones, pixelsPerPoint: Double, time: Double, photoMeters: Double
    ) -> [SIMD4<Float>] {
        let light = ParkLight(sky)
        let shine = shineDirection(sky)
        let sunX = camera.sunX(sky)
        let sunPoint = (sunX ?? 0) * camera.size.x
        // Under a sun in the picture the glitter stands below it, whatever the camera's real angle to the water.
        let glint = sunX == nil ? shine : direction(
            altitude: 90 - camera.pitch + (sky.sunAltitude < 12 ? 4 : 0),
            azimuth: camera.heading + atan((sunPoint - camera.middle.x) / camera.focal) * 180 / .pi
        )
        let radius = min(18, camera.size.x * 0.042)
        // Low sun hangs lower, always under the header text.
        let sunY = zones.headerBottom + radius + 6 + 14 * (1 - min(1, max(0, sky.sunAltitude / 30)))
        let clear = max(0, 1 - max(0, sky.cloud - 0.5) * 1.6 - sky.fog * 0.35)
        let low = min(1, max(0, 1 - (sky.sunAltitude - 2) / 20))
        let warm = SIMD3(1, 0.96, 0.90) + (SIMD3(1, 0.62, 0.28) - SIMD3(1, 0.96, 0.90)) * low
        let toward = (sky.windFrom + 180) * .pi / 180, speed = sky.windKmh / 3.6
        let values: [SIMD4<Double>] = [
            SIMD4(camera.size.x, camera.size.y, pixelsPerPoint, time),
            SIMD4(camera.middle.x, camera.middle.y, camera.focal, photoMeters),
            SIMD4(camera.eye, sky.cloud),
            SIMD4(camera.forward, sky.rain),
            SIMD4(camera.right, sky.snow),
            SIMD4(camera.up, sky.fog),
            SIMD4(shine, Double(sky.seed % 100) * 7.31),
            SIMD4(glint, sunX == nil ? -1 : sunPoint),
            SIMD4(light.sun, light.exposure),
            SIMD4(light.zenith, flash(sky, time: time)),
            SIMD4(light.low, sunY),
            SIMD4(sin(toward) * speed, cos(toward) * speed, 0, 0),
            SIMD4(zones.headerBottom, zones.footerTop, radius, clear),
            SIMD4(warm, 0),
        ]
        return values.map { SIMD4<Float>($0) }
    }

    /// Toward the sun, or after dusk toward a moon high in the south.
    public static func shineDirection(_ sky: SkyScene) -> SIMD3<Double> {
        sky.sunAltitude < -4
            ? direction(altitude: 38, azimuth: 170)
            : direction(altitude: max(3, sky.sunAltitude), azimuth: sky.sunAzimuth)
    }

    /// Two soft flashes every nine seconds, well under the three a second that can trigger seizures.
    private static func flash(_ sky: SkyScene, time: Double) -> Double {
        guard sky.hasThunder else { return 0 }
        let phase = time.truncatingRemainder(dividingBy: 9)
        return phase < 0.5 ? (1 - phase * 2) * 0.8 : (0.7..<1).contains(phase) ? (1 - phase) * 1.4 : 0
    }

    private static func direction(altitude: Double, azimuth: Double) -> SIMD3<Double> {
        let height = altitude * .pi / 180, turn = azimuth * .pi / 180
        return SIMD3(sin(turn) * cos(height), cos(turn) * cos(height), sin(height))
    }
}
