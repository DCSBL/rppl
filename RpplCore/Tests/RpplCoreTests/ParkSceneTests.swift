import Foundation
import Testing
@testable import RpplCore

@Suite("ParkScene")
struct ParkSceneTests {
    private static let place = ParkCoordinate(lat: 52, lon: 5)
    private static let zones = ParkTextZones(headerBottom: 90, footerTop: 230)
    private static let metersPerDegree = 111_320.0

    private func coordinate(_ east: Double, _ north: Double) -> MapCoordinate {
        MapCoordinate(
            latitude: 52 + north / Self.metersPerDegree,
            longitude: 5 + east / (Self.metersPerDegree * cos(52 * Double.pi / 180))
        )
    }

    private func cable(_ points: [(Double, Double)]) -> ParkCable {
        ParkCable(points: points.map {
            let point = coordinate($0.0, $0.1)
            return ParkCablePoint(lat: point.latitude, lon: point.longitude)
        })
    }

    private var rectangle: ParkCable { cable([(-150, 60), (150, 60), (150, -60), (-150, -60)]) }

    private func sky(altitude: Double = 30, azimuth: Double = 200, cloud: Double = 0, seed: UInt32 = 1) -> SkyScene {
        SkyScene(sunAltitude: altitude, sunAzimuth: azimuth, cloud: cloud, seed: seed)
    }

    private func camera(_ scene: ParkScene, _ sky: SkyScene) -> ParkCamera {
        ParkCamera(scene: scene, sky: sky, size: SIMD2(370, 300), zones: Self.zones)
    }

    @Test func towersStandOutsideTheLoopAndLeanIn() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        #expect(scene.towers.count == 4)
        for (tower, bend) in zip(scene.towers, scene.cable) {
            let foot = hypot(tower.foot.x, tower.foot.y), top = hypot(tower.top.x, tower.top.y)
            #expect(abs(tower.wheel.x - bend.x) < 0.01 && abs(tower.wheel.y - bend.y) < 0.01)
            #expect(foot > top && top > hypot(bend.x, bend.y))
        }
        // A corner of 90°: the foot stands on its diagonal.
        let corner = scene.towers[1]
        #expect(abs((corner.foot.x - corner.wheel.x) - (corner.foot.y - corner.wheel.y)) < 0.5)
    }

    @Test func aCableWithTwoTowersStandsOnLadders() throws {
        let scene = ParkScene(place: Self.place, cables: [cable([(-80, 0), (80, 0)])])
        #expect(scene.towers.map(\.wheel.x).map { $0.rounded() } == [-80, 80])
        let frames = try scene.towers.map { try #require($0.frame) }
        // The ladders stand across the cable.
        #expect(frames.allSatisfy { $0.feet.map { $0.y.rounded() }.sorted() == [-4, 4] })
    }

    @Test func towersComeUpOutOfTheFog() {
        let scene = ParkScene(place: Self.place, cables: [rectangle]), clear = SkyScene(sunAltitude: 40, cloud: 1)
        var thick = clear
        thick.fog = 1
        func opacity(_ sky: SkyScene) -> Float {
            let corners = ParkDrawing(scene: scene, sky: sky, camera: camera(scene, clear), zones: Self.zones, time: 0).corners
            return stride(from: 1, to: corners.count, by: 3).map { corners[$0].w }.reduce(0, +)
        }
        #expect(opacity(thick) < opacity(clear) && opacity(thick) > opacity(clear) * 0.4)
    }

    @Test func picksTheCableOfTheSession() throws {
        let short = cable([(300, 0), (300, 150)])
        #expect(ParkScene(place: Self.place, cables: [short, rectangle]).towers.count == 4)
        let ridden = (0...100).map { step in
            let angle = Double(step) / 40 * 2 * .pi
            return coordinate(150 * cos(angle), 60 * sin(angle))
        }
        let lap = try #require(AverageLap(tracks: [ridden]))
        let scene = ParkScene(place: Self.place, cables: [short, rectangle], lap: lap)
        #expect(scene.towers.count == 4)
        #expect(scene.lap.count == lap.points.count)
        #expect(abs((scene.lap.map(\.x).max() ?? 0) - 150) < 8)
        // Drawn water lies around the cable, else the lap, else a circle.
        #expect(scene.waterline == scene.cable)
        #expect((20...48).contains(ParkScene(place: Self.place, lap: lap).waterline.count))
        #expect(ParkScene(place: Self.place).waterline.count == 12)
        // A cable on another lake is not this session's.
        #expect(ParkScene(place: Self.place, cables: [cable([(5_000, 0), (5_200, 0)])]).towers.isEmpty)
    }

    @Test func showsTheOtherCablesOnThePhoto() {
        let short = cable([(300, 0), (300, 150)]), away = cable([(700, 0), (900, 0)])
        let scene = ParkScene(place: Self.place, cables: [short, rectangle, away], photos: [Self.place])
        #expect(scene.towers.count == 4 && scene.otherCables.map(\.count) == [2])
        #expect(ParkScene(place: Self.place, cables: [short, rectangle]).otherCables.isEmpty)
    }

    @Test func aParkPageFitsTheOtherCablesToo() {
        let short = cable([(300, 0), (300, 150)])
        let own = ParkScene(place: Self.place, cables: [short, rectangle], photos: [Self.place])
        let page = ParkScene(place: Self.place, cables: [short, rectangle], photos: [Self.place], fitsAllCables: true)
        #expect(page.landmarks.count == own.landmarks.count + 4)
        #expect(page.landmarks.contains { $0.x > 290 })
        #expect(!own.landmarks.contains { $0.x > 290 })
    }

    @Test func aParkPageTakesThePhotoWithMostCables() {
        // The biggest cable has a photo of its own, but the photo in the middle holds both cables.
        let east = cable([(250, 60), (400, 60), (400, -60), (250, -60), (250, 0)])
        let middle = Self.place
        let own = ParkCoordinate(lat: coordinate(300, 0).latitude, lon: coordinate(300, 0).longitude)
        let alone = ParkScene(place: Self.place, cables: [rectangle, east], photos: [middle, own])
        let page = ParkScene(place: Self.place, cables: [rectangle, east], photos: [middle, own], fitsAllCables: true)
        #expect(alone.otherCables.isEmpty)
        #expect(page.otherCables.count == 1)
        #expect(abs(page.center.lon - middle.lon) < 1e-9)
    }

    @Test func findsTheCableOfAParkWithItsPinAtTheGate() {
        for park in ParkCatalog.loadBundled() where park.hasCableGeo {
            #expect(!ParkScene(place: park.location, cables: park.cables ?? []).towers.isEmpty, "\(park.id)")
        }
    }

    @Test func standsInTheMiddleOfANearbyPhoto() {
        let near = ParkCoordinate(lat: 52.0003, lon: 5), far = ParkCoordinate(lat: 52.002, lon: 5)
        let scene = ParkScene(place: Self.place, cables: [rectangle], photos: [far, near])
        #expect(scene.hasPhoto && scene.center == near)
        // Everything moves along: the cable is still where it was, 33 m south of the photo's middle.
        let middle: Double = scene.cable.map(\.y).reduce(0, +) / 4
        #expect(abs(middle + 33.4) < 0.5)
        #expect(!ParkScene(place: Self.place, cables: [rectangle], photos: [far]).hasPhoto)
    }

    @Test func withoutACableThereAreNoTowers() {
        let scene = ParkScene(place: Self.place)
        #expect(scene.towers.isEmpty && !scene.landmarks.isEmpty)
    }

    @Test(arguments: [UInt32(1), 2, 5, 40, 977]) func theCameraFitsTheParkInItsFrame(_ seed: UInt32) {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let camera = camera(scene, sky(seed: seed))
        let points = scene.landmarks.map { camera.project($0).point }
        #expect(points.allSatisfy { (19...351).contains($0.x) && (117...215).contains($0.y) })
        let width = (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0)
        let height = (points.map(\.y).max() ?? 0) - (points.map(\.y).min() ?? 0)
        #expect(width > 325 || height > 92)
        // No horizon: even the top of the picture looks down at the ground.
        #expect(camera.forward.z + camera.up.z * camera.middle.y / camera.focal < -0.1)
    }

    @Test func everyBundledCableFitsACard() throws {
        for park in ParkCatalog.loadBundled() where park.hasCableGeo {
            let scene = ParkScene(place: park.location, cables: park.cables ?? [])
            guard !scene.towers.isEmpty else { continue }
            let camera = camera(scene, sky())
            #expect(scene.landmarks.allSatisfy { (19...351).contains(camera.project($0).point.x) }, "\(park.id)")
        }
    }

    @Test func sessionsAtOneParkGetDifferentViews() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let headings = Set((0..<20).map { camera(scene, sky(cloud: 1, seed: $0)).heading })
        #expect(headings.count > 2)
        #expect(camera(scene, sky(seed: 7)) == camera(scene, sky(seed: 7)))
    }

    @Test func looksTowardTheSunAndKeepsItClearOfTheText() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        for azimuth in stride(from: 80.0, to: 290, by: 30) {
            let sky = sky(azimuth: azimuth)
            #expect((0.7...0.95).contains(camera(scene, sky).sunX(sky) ?? 0), "azimuth \(azimuth)")
        }
        let shown = sky()
        let facing = camera(scene, shown)
        #expect(facing.sunX(sky(altitude: -3.5)) == nil)
        // The moon shines on the same side whatever the view, but not through clouds.
        #expect(facing.sunX(sky(altitude: -10)) == 0.8 && facing.sunX(sky(altitude: -10, cloud: 1)) == nil)
        #expect(facing.sunX(sky(cloud: 1)) == nil)
        #expect(facing.sunX(sky(azimuth: shown.sunAzimuth + 180)) == nil)
    }

    @Test func aTurnMovesTowerTopsMoreThanTheirFeet() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let straight = camera(scene, sky()), turned = straight.turned(by: SIMD2(5, 0))
        let tower = try #require(scene.towers.first)
        func lean(_ camera: ParkCamera) -> Double { camera.project(tower.top).point.x - camera.project(tower.foot).point.x }
        #expect(abs(lean(turned) - lean(straight)) > 0.2)
        #expect(straight.turned(by: SIMD2()) == straight)
        // Back to the middle is the same view again.
        #expect(abs(turned.turned(by: SIMD2()).heading - straight.heading) < 0.001)
    }

    @Test func zoomingComesCloser() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let straight = camera(scene, sky()), closer = straight.turned(by: SIMD2(), zoom: 2)
        let tower = try #require(scene.towers.first)
        #expect(closer.project(tower.foot).scale > 1.5 * straight.project(tower.foot).scale)
        #expect(straight.turned(by: SIMD2(), zoom: 1) == straight)
    }

    @Test func aShiftAndARecenterMoveTheView() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let straight = camera(scene, sky())
        let centred = straight.turned(by: SIMD2(), recenter: 1)
        #expect(centred.middle == straight.size / 2)
        #expect(straight.turned(by: SIMD2(), shift: SIMD2(), recenter: 0) == straight)
        let tower = try #require(scene.towers.first)
        let moved = straight.turned(by: SIMD2(), shift: SIMD2(40, 0))
        #expect(abs(moved.project(tower.foot).point.x - straight.project(tower.foot).point.x) > 1)
    }

    @Test func zoomToFitKeepsTheParkInThePicture() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let straight = camera(scene, sky())
        let zoom = straight.zoomToFit(scene.landmarks)
        let closer = straight.turned(by: SIMD2(), zoom: zoom, recenter: 1)
        let xs = scene.landmarks.map { closer.project($0).point.x }
        let left = try #require(xs.min()), right = try #require(xs.max())
        #expect(left > -2 && right < closer.size.x + 2)
    }

    @Test func aWholeTurnTakesTheSunOutOfTheViewAndBringsItBack() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let sky = sky(), straight = camera(scene, sky)
        let start = straight.sunX(sky) ?? 0
        for degrees in stride(from: 100.0, through: 260, by: 10) {
            let x = straight.turned(by: SIMD2(degrees, 0)).sunX(sky) ?? 0
            #expect(x < -0.3 || x > 1.3, "\(degrees) degrees")
        }
        #expect(abs((straight.turned(by: SIMD2(360, 0)).sunX(sky) ?? 0) - start) < 0.001)
    }

    @Test func aTurnNeverSwitchesTheSunOnOrOff() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        for azimuth in stride(from: 0.0, to: 360, by: 20) {
            let sky = sky(azimuth: azimuth), straight = camera(scene, sky)
            var last = straight.sunX(sky)
            for degrees in stride(from: 0.0, through: 50, by: 1) {
                let now = straight.turned(by: SIMD2(degrees, 0)).sunX(sky)
                #expect((now == nil) == (last == nil))
                if let now, let before = last { #expect(now <= before && before - now < 0.09) }
                last = now
            }
        }
    }

    @Test func aSessionLooksTheSameWayOnItsCardAndItsDetail() {
        let detail = ParkTextZones(headerBottom: 300, footerTop: 520, trailing: 110)
        for park in ParkCatalog.loadBundled() where park.hasCableGeo {
            let scene = ParkScene(place: park.location, cables: park.cables ?? []), sky = sky(seed: 11)
            let large = ParkCamera(scene: scene, sky: sky, size: SIMD2(664, 951), zones: detail)
            #expect(large.heading == camera(scene, sky).heading && large.pitch == camera(scene, sky).pitch, "\(park.id)")
        }
    }

    @Test func drawsWhatStandsInThePark() throws {
        let scene = ParkScene(place: Self.place, cables: [rectangle]), calm = sky()
        func corners(_ scene: ParkScene, _ sky: SkyScene, tilesTop: Double = .infinity) -> [SIMD4<Float>] {
            ParkDrawing(scene: scene, sky: sky, camera: camera(scene, sky), zones: Self.zones, time: 3, tilesTop: tilesTop).corners
        }
        let dry = corners(scene, calm)
        #expect(!dry.isEmpty && dry.count.isMultiple(of: 9))
        #expect(dry.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite })
        #expect(corners(ParkScene(place: Self.place), calm).isEmpty)
        var rain = calm, snow = calm
        rain.rain = 1
        snow.snow = 1
        #expect(corners(scene, rain).count > dry.count + 900 && corners(scene, snow).count > dry.count + 900)
        // Behind tiles every edge is soft, above them nothing changes.
        let covered = corners(scene, calm, tilesTop: -1_000)
        #expect(stride(from: 2, to: covered.count, by: 3).allSatisfy { covered[$0].y >= 3 })
        #expect(corners(scene, calm, tilesTop: 10_000) == dry)
    }

    @Test func staysClearOfButtonsAtTheSide() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let zones = ParkTextZones(headerBottom: 300, footerTop: 520, trailing: 110)
        let camera = ParkCamera(scene: scene, sky: sky(), size: SIMD2(466, 678), zones: zones)
        #expect(scene.landmarks.allSatisfy { camera.project($0).point.x < 466 - 110 })
    }

    @Test func fitsTheParkIntoWhatIsOnScreenInALowWindow() {
        // A wide, low window (iPhone Duo or iPhone in landscape): the open part of the page lies below the bottom edge.
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        let zones = ParkTextZones(headerBottom: 330, footerTop: 550, leading: 0, trailing: 0)
        let size = SIMD2(956.0, 440.0)
        let frame = zones.frame(width: size.x, height: size.y)
        #expect(frame.w <= size.y - 16 && frame.w - frame.y > 100 && frame.x >= size.x * 0.45)
        let camera = ParkCamera(scene: scene, sky: sky(), size: size, zones: zones)
        for mark in scene.landmarks {
            let point = camera.project(mark).point
            #expect(point.y < size.y && point.x > 0 && point.x < size.x)
        }
        // A tall window is as before.
        #expect(zones.frame(width: 400, height: 900) == zones.frame(width: 400))
    }

    @Test func lightFollowsSunAndClouds() {
        let noon = ParkLight(sky(altitude: 55)), evening = ParkLight(sky(altitude: 4)), night = ParkLight(sky(altitude: -30))
        #expect(evening.sun.x / evening.sun.z > 2 * noon.sun.x / noon.sun.z)
        #expect(night.low.sum() < 0.3 * noon.low.sum())
        #expect(night.day == 0.1 && noon.day == 1)
        let grey = ParkLight(sky(altitude: 55, cloud: 1)), greyNight = ParkLight(sky(altitude: -30, cloud: 1))
        #expect(greyNight.sun.sum() > 0.4 * grey.sun.sum() && greyNight.sun.sum() < grey.sun.sum())
        #expect(grey.sun.sum() < noon.sun.sum())
        #expect(abs(grey.zenith.x - grey.zenith.z) < abs(noon.zenith.x - noon.zenith.z))
        #expect(evening.tint.max() == 1)
        for light in [noon, evening, night, grey, greyNight] {
            let luminance = (light.backdrop * SIMD3(0.2126, 0.7152, 0.0722)).sum()
            #expect(1.05 / (luminance + 0.05) >= 7)
        }
    }

    @Test func tellsTheShaderWhereTheSunIs() {
        let scene = ParkScene(place: Self.place, cables: [rectangle])
        func values(_ sky: SkyScene, time: Double = 0) -> [SIMD4<Float>] {
            ParkUniforms.values(camera: camera(scene, sky), sky: sky, zones: Self.zones, pixelsPerPoint: 2, time: time, photoMeters: 900, wideMeters: 4_500, screenScale: 3)
        }
        let day = values(sky())
        #expect(day.count == 14 && day[10].w == 4_500 && day[13].x == 0)
        #expect(day[7].w > 0.7 * 370 && day[12].z == 1)
        #expect(values(sky(cloud: 1))[7].w < 0)
        var storm = sky(cloud: 1)
        storm.hasThunder = true
        #expect(values(storm, time: 0)[9].w > 0 && values(storm, time: 5)[9].w == 0)
        #expect(ParkUniforms.shineDirection(sky(altitude: -20)).z > 0.5)
    }
}
