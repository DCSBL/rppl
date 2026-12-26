import Metal
import RpplCore
import Testing
@testable import Rppl

/// Fails when a Dutch cable was traced or moved without running `scripts/park-photos.py`.
@MainActor
struct ParkPhotosTests {
    @Test func everyDutchCableHasItsPhoto() {
        for park in ParkCatalog.loadBundled() where park.timezone == "Europe/Amsterdam" {
            for cable in park.cables ?? [] where (cable.points?.count ?? 0) >= 2 {
                #expect(ParkScene(place: park.location, cables: [cable], photos: ParkPhotos.centers).hasPhoto, "\(park.id)")
            }
        }
    }

    @Test func readsAPhoto() async throws {
        let park = try #require(ParkCatalog.loadBundled().first { $0.id == "project7-rotterdam" })
        let scene = ParkScene(place: park.location, cables: park.cables ?? [], photos: ParkPhotos.centers)
        let ground = try #require(await ParkPhotos.shared.ground(for: scene))
        #expect(ground.photo.width == 2_048 && ground.terrain.width == 1_024 && ground.around.width == 1_024)
    }
}
