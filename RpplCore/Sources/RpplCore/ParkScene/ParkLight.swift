import Foundation

/// The light on a park: linear colours for its sun and sky, from the sun's height and the clouds. At night a moon shines,
/// always the same one and brighter than life: the park has to stay visible.
public struct ParkLight: Equatable, Sendable {
    public let sun: SIMD3<Double>
    /// Sky straight up, and low above the ground.
    public let zenith: SIMD3<Double>
    public let low: SIMD3<Double>
    public let exposure: Double
    /// 0.1 at night to 1.
    public let day: Double

    private struct Stop {
        let altitude: Double
        let sun: SIMD3<Double>
        let zenith: SIMD3<Double>
        let low: SIMD3<Double>
        let exposure: Double
    }

    private static let stops = [
        Stop(altitude: -14, sun: SIMD3(0.40, 0.48, 0.66), zenith: SIMD3(0.05, 0.085, 0.17), low: SIMD3(0.10, 0.145, 0.24), exposure: 1.25),
        Stop(altitude: -6, sun: SIMD3(0.38, 0.40, 0.58), zenith: SIMD3(0.06, 0.09, 0.21), low: SIMD3(0.20, 0.19, 0.31), exposure: 1.1),
        Stop(altitude: -1, sun: SIMD3(0.62, 0.32, 0.30), zenith: SIMD3(0.09, 0.12, 0.32), low: SIMD3(0.66, 0.33, 0.30), exposure: 0.98),
        Stop(altitude: 4, sun: SIMD3(1.75, 0.84, 0.38), zenith: SIMD3(0.13, 0.19, 0.42), low: SIMD3(1, 0.55, 0.32), exposure: 0.98),
        Stop(altitude: 12, sun: SIMD3(1.35, 1.02, 0.70), zenith: SIMD3(0.14, 0.32, 0.60), low: SIMD3(0.74, 0.68, 0.60), exposure: 1),
        Stop(altitude: 26, sun: SIMD3(1.22, 1.10, 0.94), zenith: SIMD3(0.15, 0.36, 0.70), low: SIMD3(0.52, 0.68, 0.84), exposure: 1.02),
        Stop(altitude: 60, sun: SIMD3(1.2, 1.17, 1.1), zenith: SIMD3(0.15, 0.38, 0.74), low: SIMD3(0.48, 0.68, 0.90), exposure: 1.05),
    ]

    public init(_ sky: SkyScene) {
        let altitude = min(60, max(-14, sky.sunAltitude))
        let index = max(1, Self.stops.firstIndex { $0.altitude >= altitude } ?? 1)
        let from = Self.stops[index - 1], to = Self.stops[index]
        let part = (altitude - from.altitude) / (to.altitude - from.altitude)
        func mix(_ left: SIMD3<Double>, _ right: SIMD3<Double>, _ share: Double) -> SIMD3<Double> { left + (right - left) * share }
        let daylight = min(1, max(0.1, (altitude + 9) / 24))
        let ramp = min(1, max(0, (sky.cloud - 0.55) / 0.45))
        // Clouds at night let less moonlight through, but not next to none.
        let clouds = pointwiseMax(SIMD3(0.42, 0.50, 0.64), SIMD3(repeating: daylight)), overcast = ramp * ramp * (3 - 2 * ramp)
        day = daylight
        sun = mix(mix(from.sun, to.sun, part), SIMD3(0.62, 0.67, 0.74) * clouds, overcast * 0.9)
        zenith = mix(mix(from.zenith, to.zenith, part), SIMD3(0.30, 0.37, 0.45) * clouds, overcast)
        low = mix(mix(from.low, to.low, part), SIMD3(0.46, 0.53, 0.60) * clouds, overcast)
        exposure = from.exposure + (to.exposure - from.exposure) * part
    }

    /// One dark colour of this light for behind white text (7:1), where there is no photo or none is wanted.
    public var backdrop: SIMD3<Double> {
        let color = zenith * 0.6 + low * 0.1
        let luminance = (color * SIMD3(0.2126, 0.7152, 0.0722)).sum()
        return color * min(1, 0.095 / max(luminance, 0.001))
    }

    /// The sun's colour at full brightness, for whatever it shines on.
    public var tint: SIMD3<Double> { sun / max(sun.max(), 0.001) }
}
