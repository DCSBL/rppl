import Foundation
import Testing
@testable import RpplCore

@Suite("ParkPhotoSource")
struct ParkPhotoSourceTests {
    @Test func coversDutchParksOnly() throws {
        let parks = ParkCatalog.loadBundled()
        let dutch = try #require(parks.first { $0.id == "project7-rotterdam" })
        let german = try #require(parks.first { $0.id == "blaue-lagune-wachtendonk" })
        #expect(ParkPhotoSource(park: dutch) == .netherlands)
        #expect(ParkPhotoSource(park: german) == nil)
        #expect(ParkPhotoSource(park: nil) == nil)
    }

    /// Without a cable the middle is where the rider was, and that must not be sent anywhere.
    @Test func needsATracedCable() {
        let place = ParkCoordinate(lat: 52, lon: 5)
        let cable = ParkCable(points: [ParkCablePoint(lat: 52, lon: 5), ParkCablePoint(lat: 52.001, lon: 5)])
        #expect(ParkScene(place: place, photo: .netherlands).photo == nil)
        #expect(ParkScene(place: place, cables: [cable], photo: .netherlands).photo == .netherlands)
    }

    /// The photo and the water must show exactly the same square.
    @Test func asksForTheSameSquareTwice() throws {
        let center = ParkCoordinate(lat: 52, lon: 5)
        let photo = try query(ParkPhotoSource.netherlands.photoURL(center: center, sideMeters: 900, pixels: 2_048))
        let water = try query(ParkPhotoSource.netherlands.waterURL(center: center, sideMeters: 900, pixels: 1_024))
        #expect(photo["bbox"] == water["bbox"])
        let box = try #require(photo["bbox"]).split(separator: ",").compactMap { Double($0) }
        #expect(box.count == 4)
        // 900 m on the ground, stretched by the projection.
        #expect(abs((box[2] - box[0]) * cos(52 * .pi / 180) - 900) < 0.1)
        #expect(abs((box[0] + box[2]) / 2 - 556_597.45) < 0.1)
        #expect(abs((box[1] + box[3]) / 2 - 6_800_125.45) < 0.1)
    }

    private func query(_ url: URL?) throws -> [String: String] {
        let url = try #require(url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
}
