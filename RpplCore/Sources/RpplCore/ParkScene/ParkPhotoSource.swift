import Foundation

/// Open aerial photos that may be edited and kept, with a map that shows the water of the same square. Apple Maps
/// images may not be edited, so a park no source covers has no scene.
public enum ParkPhotoSource: String, Hashable, Sendable {
    /// PDOK: the national aerial photo (CC BY 4.0) and the water of TOP10NL (CC0).
    case netherlands

    /// Nil when no source covers the park.
    public init?(park: Park?) {
        guard park?.timezone == "Europe/Amsterdam" else { return nil }
        self = .netherlands
    }

    /// Whom the licence asks to name, and the licence.
    public var credit: String { "opendata.beeldmateriaal.nl, CC BY 4.0" }
    public var license: URL? { URL(string: "https://creativecommons.org/licenses/by/4.0/") }

    /// A square photo of `sideMeters` around `center`, north up.
    public func photoURL(center: ParkCoordinate, sideMeters: Double, pixels: Int) -> URL? {
        Self.map("hwh/luchtfotorgb/wms/v1_0", layer: "Actueel_ortho25", format: "image/jpeg", center: center, sideMeters: sideMeters, pixels: pixels)
    }

    /// The same square as a map with only the water, in light blue on white.
    public func waterURL(center: ParkCoordinate, sideMeters: Double, pixels: Int) -> URL? {
        Self.map("brt/top10nl/wms/v1_0", layer: "waterdeel", format: "image/png", center: center, sideMeters: sideMeters, pixels: pixels)
    }

    private static func map(
        _ path: String, layer: String, format: String, center: ParkCoordinate, sideMeters: Double, pixels: Int
    ) -> URL? {
        // Web Mercator: metres grow with the distance to the equator.
        let radius = 6_378_137.0, latitude = center.lat * .pi / 180
        let x = radius * center.lon * .pi / 180, y = radius * log(tan(.pi / 4 + latitude / 2))
        let half = sideMeters / 2 / cos(latitude)
        let box = [x - half, y - half, x + half, y + half].map { String(format: "%.2f", $0) }.joined(separator: ",")
        var url = URLComponents(string: "https://service.pdok.nl/\(path)")
        url?.queryItems = [
            "service": "WMS", "version": "1.3.0", "request": "GetMap", "layers": layer, "styles": "", "crs": "EPSG:3857",
            "bbox": box, "width": "\(pixels)", "height": "\(pixels)", "format": format,
        ].sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url?.url
    }
}
