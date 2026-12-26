import Foundation

/// Where the sun stands for a place and a moment (low-precision almanac formula, good to about 0.1°).
public struct SolarPosition: Equatable, Sendable {
    /// Degrees above the horizon; negative after sunset.
    public var altitudeDegrees: Double
    /// Degrees clockwise from true north, 0..<360.
    public var azimuthDegrees: Double

    public init(altitudeDegrees: Double, azimuthDegrees: Double) {
        self.altitudeDegrees = altitudeDegrees
        self.azimuthDegrees = azimuthDegrees
    }

    public init(date: Date, latitude: Double, longitude: Double) {
        let rad = Double.pi / 180
        /// Days since J2000.0.
        let days = date.timeIntervalSince1970 / 86_400 - 10_957.5
        let anomaly = (357.528 + 0.9856003 * days) * rad
        let ecliptic = (280.46 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.02 * sin(2 * anomaly)) * rad
        let obliquity = 23.439 * rad
        let rightAscension = atan2(cos(obliquity) * sin(ecliptic), cos(ecliptic))
        let declination = asin(sin(obliquity) * sin(ecliptic))
        let siderealDegrees = ((18.697374558 + 24.06570982441908 * days) * 15).truncatingRemainder(dividingBy: 360)
        let hourAngle = (siderealDegrees + longitude) * rad - rightAscension
        let lat = latitude * rad
        let altitude = asin(sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(-sin(hourAngle), tan(declination) * cos(lat) - sin(lat) * cos(hourAngle))
        altitudeDegrees = altitude / rad
        azimuthDegrees = (azimuth / rad + 360).truncatingRemainder(dividingBy: 360)
    }
}
