import Foundation

/// Where text stands in a park picture, in points from its top. The park shows in between, clear of `leading` and
/// `trailing`: on iPhone Duo buttons and clock stand beside the content.
public struct ParkTextZones: Hashable, Sendable {
    public let headerBottom: Double
    public let footerTop: Double
    public let leading: Double
    public let trailing: Double

    /// How far out of focus the park is behind tiles, in points.
    static let tileBlur = 3.0

    public init(headerBottom: Double, footerTop: Double, leading: Double = 0, trailing: Double = 0) {
        self.headerBottom = headerBottom
        self.footerTop = footerTop
        self.leading = leading
        self.trailing = trailing
    }

    /// Room for lap and towers (minX, minY, maxX, maxY): clear of the text, with some of the far shore above it and of
    /// the water below it. With the picture's `height`, only what is on screen counts: in a low landscape window the
    /// open part of the page can lie below the bottom edge, and the park would be fitted into room nobody sees. If too
    /// little is left the park moves up behind the lower rows of text, and in a wide window to the trailing side, where
    /// the text does not reach.
    public func frame(width: Double, height: Double? = nil) -> SIMD4<Double> {
        var top = headerBottom, bottom = footerTop, left = leading
        if let height {
            let cut = bottom > height - 16
            bottom = min(bottom, height - 16)
            if cut, bottom - top < Self.leastRoom {
                top = max(0, bottom - Self.leastRoom)
                if width > 1.5 * height { left = max(left, width * 0.45) }
            }
        }
        let room = bottom - top
        return SIMD4(left + 20, top + room * 0.2, width - trailing - 20, bottom - min(24, room * 0.11))
    }

    /// The least height the park is fitted into, in points.
    static let leastRoom = 150.0
}

/// What the ground shader (`ParkShader` in the app) reads, in its order.
public enum ParkUniforms {
    /// `pixelsPerPoint` is for the ground, `screenScale` for the picture that is shown. Below
    /// `tilesTop` tiles cover the park, which is out of focus there; `dim` (0...1) darkens all of it.
    public static func values(
        camera: ParkCamera, sky: SkyScene, zones: ParkTextZones, pixelsPerPoint: Double, time: Double, photoMeters: Double,
        wideMeters: Double, screenScale: Double, tilesTop: Double = .infinity, dim: Double = 0
    ) -> [SIMD4<Float>] {
        let light = ParkLight(sky)
        let shine = shineDirection(sky)
        let sunX = camera.sunX(sky)
        let sunPoint = (sunX ?? 0) * camera.size.x
        // With the sun ahead the glitter comes toward the viewer, whatever the camera's real angle to the water.
        let glint = sunX == nil ? shine : direction(
            // From the session's own angle, not the one it is seen from now: leaning the view moves the glitter over the water.
            altitude: 90 - (camera.pitch - camera.turn.y) + (sky.sunAltitude < 12 ? 4 : 0),
            azimuth: camera.heading + atan((sunPoint - camera.middle.x) / camera.focal) * 180 / .pi
        )
        let clear = max(0, 1 - max(0, sky.cloud - 0.5) * 1.6 - sky.fog * 0.35)
        let toward = (sky.windFrom + 180) * .pi / 180, speed = sky.windKmh / 3.6
        let values: [SIMD4<Double>] = [
            SIMD4(camera.size.x, camera.size.y, pixelsPerPoint, time),
            SIMD4(camera.middle.x, camera.middle.y, camera.focal, photoMeters),
            SIMD4(camera.eye, sky.cloud),
            SIMD4(camera.forward, sky.rain),
            SIMD4(camera.right, sky.snow),
            SIMD4(camera.up, sky.fog),
            SIMD4(shine, Double(sky.seed % 100) * 7.31),
            SIMD4(glint, sunX == nil ? -1e5 : sunPoint),
            SIMD4(light.sun, light.exposure),
            SIMD4(light.zenith, flash(sky, time: time)),
            SIMD4(light.low, wideMeters),
            SIMD4(sin(toward) * speed, cos(toward) * speed, screenScale, dim),
            SIMD4(zones.headerBottom, zones.footerTop, clear, min(tilesTop, 1e5)),
            SIMD4(camera.turn.y, 0, 0, 0),
        ]
        return values.map { SIMD4<Float>($0) }
    }

    /// Toward the sun, or after dusk toward a moon high in the south.
    public static func shineDirection(_ sky: SkyScene) -> SIMD3<Double> {
        sky.hasMoon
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
