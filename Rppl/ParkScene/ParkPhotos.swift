import Foundation
import ImageIO
import RpplCore

/// The aerial photos that come with the app, with a picture of what the ground is made of. Made by
/// `scripts/park-photos.py`; nothing is downloaded. A park without a photo gets drawn land.
final class ParkPhotos {
    static let shared = ParkPhotos()

    /// Side of the square photo.
    nonisolated static let sideMeters = 900.0
    /// Side of the coarse photo of everything around it.
    nonisolated static let wideMeters = 4_500.0
    private nonisolated static let photoPixels = 2_048
    private nonisolated static let groundPixels = 1_024
    private nonisolated static let widePixels = 1_024
    /// Parks kept on the GPU, about 34 MB each. A logbook shows one or two at a time.
    private static let keepOnGPU = 2

    /// File names without `aerial_` or `ground_`, by the middle of the photo they name.
    private static let names: [ParkCoordinate: String] = {
        let files = Bundle.main.urls(forResourcesWithExtension: "webp", subdirectory: nil) ?? []
        return files.reduce(into: [:]) { names, file in
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 3, parts[0] == "aerial", let lat = Double(parts[1]), let lon = Double(parts[2]) else { return }
            names[ParkCoordinate(lat: lat, lon: lon)] = "\(parts[1])_\(parts[2])"
        }
    }()

    static var centers: [ParkCoordinate] { Array(names.keys) }

    /// Whose photos they are; the licence asks to say so, and that they were changed.
    static let credit = "opendata.beeldmateriaal.nl, CC BY 4.0"
    static let license = URL(string: "https://creativecommons.org/licenses/by/4.0/")

    /// By the middle of the photo, or by the line the land is drawn around.
    private var grounds: [(key: [SIMD2<Double>], task: Task<ParkGround?, Never>)] = []

    private init() {}

    static func covers(_ park: Park?) -> Bool {
        park.map { ParkScene(place: $0.location, cables: $0.cables ?? [], photos: centers).hasPhoto } ?? false
    }

    /// Nil without a GPU.
    func ground(for park: ParkScene) async -> ParkGround? {
        let name = Self.names[park.center]
        let key = [SIMD2(park.center.lat, park.center.lon)] + (name == nil ? park.waterline : [])
        if let known = grounds.first(where: { $0.key == key }) { return await known.task.value }
        let task = Task { await Self.load(name, for: park) }
        grounds.append((key, task))
        if grounds.count > Self.keepOnGPU { grounds.removeFirst() }
        return await task.value
    }

    private static func load(_ name: String?, for park: ParkScene) async -> ParkGround? {
        do {
            return try await StoreIO.runOffMain {
                guard let renderer = ParkRenderer.shared else { return nil }
                guard let name else { return renderer.ground(for: park) }
                guard let aerial = image("aerial_" + name), let ground = image("ground_" + name),
                      let wide = image("wide_" + name), let wideWater = image("widewater_" + name),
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

    private nonisolated static func image(_ name: String) -> CGImage? {
        Bundle.main.url(forResource: name, withExtension: "webp")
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
