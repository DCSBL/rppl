import Metal
import RpplCore
import Testing
@testable import Rppl

/// Fails when a cable was traced or moved without running `scripts/park-photos.py`.
@MainActor
struct ParkPhotosTests {
    /// There are no open aerial photos of the English parks, and the one of Pinneberg is older than its lake.
    private let photographed = ParkCatalog.loadBundled().filter {
        $0.timezone != "Europe/London" && $0.id != "cablesport-arena-pinneberg"
    }

    @Test func everyCableHasItsPhoto() {
        for park in photographed {
            for cable in park.cables ?? [] where (cable.points?.count ?? 0) >= 2 {
                #expect(ParkScene(place: park.location, cables: [cable], photos: ParkPhotos.centers).hasPhoto, "\(park.id)")
            }
        }
    }

    @Test func everyPhotoNamesItsOwner() throws {
        for park in photographed where park.cables?.contains(where: { ($0.points?.count ?? 0) >= 2 }) == true {
            #expect(ParkPhotos.credit(for: park) != nil, "\(park.id)")
        }
        let credit = try #require(ParkPhotos.credit(for: photographed.first { $0.id == "project7-rotterdam" }))
        #expect(credit.owner == "opendata.beeldmateriaal.nl, CC BY 4.0")
        #expect(credit.license.absoluteString == "https://creativecommons.org/licenses/by/4.0/")
    }

    @Test func readsAPhoto() async throws {
        let park = try #require(ParkCatalog.loadBundled().first { $0.id == "project7-rotterdam" })
        let scene = ParkScene(place: park.location, cables: park.cables ?? [], photos: ParkPhotos.centers)
        let ground = try #require(await ParkPhotos.shared.ground(for: scene))
        #expect(ground.photo.width == 2_048 && ground.terrain.width == 1_024 && ground.around.width == 1_024)
    }
}
