import Foundation
import ImageIO
import RpplCore

/// The aerial photos of the parks, with a picture of what the ground is made of. Made by `scripts/park-photos.py`; they
/// come with the app and with park data updates. A park without a photo gets drawn land.
final class ParkPhotos {
    static let shared = ParkPhotos()

    /// Side of the square photo.
    nonisolated static let sideMeters = 900.0
    /// Side of the coarse photo of everything around it.
    nonisolated static let wideMeters = 4_500.0
    private nonisolated static let photoPixels = 2_048
    private nonisolated static let groundPixels = 1_024
    private nonisolated static let widePixels = 1_024
    /// Parks kept on the GPU for the next time, about 34 MB each. A park on screen stays whatever this says.
    private static let keepOnGPU = 2

    /// The four pictures of every place, by the middle of its photo: the app's own, and on top of them what came with a
    /// park data update.
    private static var pictures = findPictures()

    static var centers: [ParkCoordinate] { Array(pictures.keys) }

    /// After a park data update.
    static func reload() {
        pictures = findPictures()
        // Files keep their name when a photo is replaced.
        shared.grounds = []
    }

    nonisolated static func bundled(_ file: String) -> Data? {
        Bundle.main.url(forResource: file, withExtension: nil).flatMap { try? Data(contentsOf: $0) }
    }

    /// One place on the disk: `<kind>_<latitude>_<longitude>.webp`.
    private nonisolated struct Pictures: Sendable {
        var files: [String: URL] = [:]

        static let kinds = ["aerial", "ground", "wide", "widewater"]
    }

    private static func findPictures() -> [ParkCoordinate: Pictures] {
        var places: [ParkCoordinate: Pictures] = [:]
        let own = Bundle.main.urls(forResourcesWithExtension: "webp", subdirectory: nil) ?? []
        let downloaded = ParkDataStore.app.activePhotosDirectory()
            .flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        for file in own + downloaded {
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, Pictures.kinds.contains(String(parts[0])),
                  let lat = Double(parts[1]), let lon = Double(parts[2]) else { continue }
            places[ParkCoordinate(lat: lat, lon: lon), default: Pictures()].files[String(parts[0])] = file
        }
        return places.filter { $0.value.files.count == Pictures.kinds.count }
    }

    /// Whose photo a park has. The licences ask to say so, and that it was changed.
    struct Credit: Equatable {
        let owner: String
        let license: URL
    }

    /// Nil for a park without a photo.
    static func credit(for park: Park?) -> Credit? {
        guard let park else { return nil }
        let scene = ParkScene(place: park.location, cables: park.cables ?? [], photos: centers, fitsAllCables: true)
        return scene.hasPhoto ? pictures[scene.center].flatMap { credit(in: $0.files["aerial"]) } : nil
    }

    /// The script writes it in the photo: the owner, a space, the link to the licence.
    private static func credit(in file: URL?) -> Credit? {
        let source = file.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        let tiff = properties?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        guard let text = tiff?[kCGImagePropertyTIFFCopyright] as? String, let space = text.lastIndex(of: " "),
              let license = URL(string: String(text[text.index(after: space)...])) else { return nil }
        return Credit(owner: String(text[..<space]), license: license)
    }

    /// By the middle of the photo, or by the line the land is drawn around.
    private var grounds: [(key: [SIMD2<Double>], task: Task<ParkGround?, Never>)] = []

    private init() {
        // About the rows of two screens: at 3 MB a photo, all parks together would take over 250 MB.
        thumbnails.totalCostLimit = 48 * 1_024 * 1_024
    }

    private let thumbnails = NSCache<NSString, CGImage>()

    /// Side in metres of the square `thumbnail` shows.
    nonisolated static let thumbnailMeters = sideMeters / 2

    /// A small square of the aerial photo around the park with its cables on it, for rows of a list. Nil without a photo.
    func thumbnail(for park: Park) async -> ParkThumbnail? {
        // The photo with most cables on it, as on the park page: the photo of the biggest cable can leave others out.
        let scene = ParkScene(place: park.location, cables: park.cables ?? [], photos: Self.centers, fitsAllCables: true)
        guard scene.hasPhoto, let file = Self.pictures[scene.center]?.files["aerial"] else { return nil }
        let key = file.lastPathComponent as NSString
        if !hasWarmedThumbnails {
            hasWarmedThumbnails = true
            let all = Self.pictures.values.compactMap { $0.files["aerial"] }
            Task(priority: .utility) { await Self.storeThumbnails(of: all) }
        }
        let image: CGImage
        if let known = thumbnails.object(forKey: key) {
            image = known
        } else {
            guard let made = try? await StoreIO.runOffMain({ Self.thumbnailImage(file) }) else { return nil }
            thumbnails.setObject(made, forKey: key, cost: made.bytesPerRow * made.height)
            image = made
        }
        let lines = Self.lines(of: park, around: scene.center)
        // Without a traced cable the pin of the park is all there is to show.
        let pin = lines.isEmpty ? Self.metres(park.location, from: scene.center) : nil
        let starts = (park.cables ?? []).flatMap(\.starts).map {
            ParkThumbnail.Start(point: Self.metres($0.point.coordinate, from: scene.center), bearing: $0.bearingDegrees)
        }
        return ParkThumbnail(image: image, wide: Self.pictures[scene.center]?.files["wide"], lines: lines, starts: starts, pin: pin)
    }

    /// Every traced cable of the park, in metres east and north of the middle of the photo.
    private static func lines(of park: Park, around center: ParkCoordinate) -> [ParkThumbnail.Line] {
        (park.cables ?? []).compactMap { cable in
            guard let points = cable.points, points.count >= 2 else { return nil }
            return ParkThumbnail.Line(points: points.map { metres($0.coordinate, from: center) }, isLoop: cable.direction?.isLoop == true)
        }
    }

    private static func metres(_ place: ParkCoordinate, from center: ParkCoordinate) -> CGPoint {
        let perDegree = 111_320.0, scale = cos(center.lat * .pi / 180)
        return CGPoint(x: (place.lon - center.lon) * scale * perDegree, y: (place.lat - center.lat) * perDegree)
    }

    private var hasWarmedThumbnails = false

    /// The small photos, made once and kept on disk: unpacking the big one for every row is what made the list slow.
    private nonisolated static let thumbnailFolder: URL = {
        let folder = URL.cachesDirectory.appending(path: "ParkThumbnails")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Where the small copy of a photo is kept. A photo that a park data update replaced keeps its name, not its date.
    private nonisolated static func thumbnailFile(of file: URL) -> URL {
        let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let name = "\(file.deletingPathExtension().lastPathComponent)-\(thumbnailPixels)-\(Int(changed.timeIntervalSince1970)).jpg"
        return thumbnailFolder.appending(path: name)
    }

    /// Makes the small photos that are not there yet, one after the other, and clears out those of photos that are gone.
    @concurrent private nonisolated static func storeThumbnails(of files: [URL]) async {
        let wanted = Set(files.map { thumbnailFile(of: $0).lastPathComponent })
        for old in (try? FileManager.default.contentsOfDirectory(atPath: thumbnailFolder.path)) ?? [] where !wanted.contains(old) {
            try? FileManager.default.removeItem(at: thumbnailFolder.appending(path: old))
        }
        for file in files where !Task.isCancelled && !FileManager.default.fileExists(atPath: thumbnailFile(of: file).path) {
            _ = thumbnailImage(file)
            await Task.yield()
        }
    }

    private nonisolated static let thumbnailPixels = 900

    /// The whole photo, small: rows turn and zoom it so the cable fits.
    private nonisolated static func thumbnailImage(_ file: URL) -> CGImage? {
        let stored = thumbnailFile(of: file)
        if let source = CGImageSourceCreateWithURL(stored as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            return image
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixels,
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let full = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        try? ParkStills.jpeg(full)?.write(to: stored, options: .atomic)
        return full
    }

    private let backdrops = NSCache<NSString, CGImage>()

    /// The coarse photo around a park, small, that fills what lies beyond the edge of a row's photo.
    func backdrop(_ file: URL) async -> CGImage? {
        let key = file.lastPathComponent as NSString
        if let known = backdrops.object(forKey: key) { return known }
        let made = try? await StoreIO.runOffMain { () -> CGImage? in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 640,
            ]
            return CGImageSourceCreateWithURL(file as CFURL, nil)
                .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
        }
        guard let image = made ?? nil else { return nil }
        backdrops.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Nil without a GPU.
    func ground(for park: ParkScene) async -> ParkGround? {
        let pictures = Self.pictures[park.center]
        let key = [SIMD2(park.center.lat, park.center.lon)] + (pictures == nil ? park.waterline : [])
        if let known = grounds.first(where: { $0.key == key }) { return await known.task.value }
        // One at a time: a logbook of many parks would otherwise unpack all their photos at once, some 70 MB each.
        let earlier = grounds.last?.task
        let task = Task<ParkGround?, Never> {
            _ = await earlier?.value
            return await Self.load(pictures, for: park)
        }
        grounds.append((key, task))
        if grounds.count > Self.keepOnGPU { grounds.removeFirst() }
        return await task.value
    }

    private static func load(_ pictures: Pictures?, for park: ParkScene) async -> ParkGround? {
        do {
            return try await StoreIO.runOffMain {
                guard let renderer = ParkRenderer.shared else { return nil }
                guard let files = pictures?.files else { return renderer.ground(for: park) }
                guard let aerial = image(files["aerial"]),
                      let ground = image(files["ground"]),
                      let wide = image(files["wide"]), let wideWater = image(files["widewater"]),
                      let photo = renderer.texture(pixels(aerial, side: photoPixels), side: photoPixels),
                      let terrain = renderer.texture(pixels(ground, side: groundPixels), side: groundPixels),
                      let around = renderer.texture(pixels(wide, water: wideWater, side: widePixels), side: widePixels) else { return nil }
                return ParkGround(photo: photo, terrain: terrain, around: around)
            }
        } catch {
            WakeLog.error(.ui, "park photo: \(error.localizedDescription)")
            return nil
        }
    }

    private nonisolated static func image(_ file: URL?) -> CGImage? {
        file
            .flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private nonisolated static func pixels(_ image: CGImage, side: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { bytes in
            guard let context = context(bytes.baseAddress, side: side) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    /// The photo, with the water in its alpha.
    private nonisolated static func pixels(_ image: CGImage, water: CGImage, side: Int) -> [UInt8] {
        var photo = pixels(image, side: side)
        let wet = pixels(water, side: side)
        for start in stride(from: 0, to: photo.count, by: 4) { photo[start + 3] = wet[start] }
        return photo
    }

    private nonisolated static func context(_ data: UnsafeMutableRawPointer?, side: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    }
}

/// The picture of a park for a row of a list, and where its cables run on it.
struct ParkThumbnail {
    struct Line {
        let points: [CGPoint]
        let isLoop: Bool
    }

    /// Where a cable starts and which way it travels, as the park map marks it.
    struct Start {
        let point: CGPoint
        /// Degrees clockwise from north, when the next traced point is known.
        let bearing: Double?
    }

    let image: CGImage
    /// The coarse photo of everything around it, for a frame that reaches past the edge of `image`.
    let wide: URL?
    let lines: [Line]
    let starts: [Start]
    /// The park's pin in metres from the middle of the photo, when no cable is traced.
    let pin: CGPoint?
}
