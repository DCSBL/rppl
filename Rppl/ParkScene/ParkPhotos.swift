import Foundation
import ImageIO
import RpplCore
import UniformTypeIdentifiers

/// The aerial photo of a park and what `ParkTerrain` read from it. `ParkPhotoSource` gives both the photo and the
/// map that shows where the water is.
final class ParkPhotos {
    static let shared = ParkPhotos()

    /// Side of the square photo.
    nonisolated static let sideMeters = 900.0
    private nonisolated static let photoPixels = 2_048
    private nonisolated static let terrainPixels = 1_024
    /// After this it is fetched again, so a new flight shows up.
    private nonisolated static let keepFor: TimeInterval = 30 * 24 * 3_600
    /// Parks kept on the GPU, about 28 MB each. A logbook shows one or two at a time.
    private static let keepOnGPU = 2

    private var grounds: [(name: String, task: Task<ParkGround?, Never>)] = []

    private init() {}

    /// Nil without the user's permission, without a photo source, without a connection the first time, or without a GPU.
    func ground(for park: ParkScene) async -> ParkGround? {
        guard UserDefaults.standard.bool(forKey: AppSettingsKey.parkPhotosEnabled), let source = park.photo else { return nil }
        let center = park.center, name = String(format: "%@_%.6f_%.6f", source.rawValue, center.lat, center.lon)
        if let known = grounds.first(where: { $0.name == name }) { return await known.task.value }
        let task = Task { await Self.load(center, from: source, name: name) }
        grounds.append((name, task))
        if grounds.count > Self.keepOnGPU { grounds.removeFirst() }
        let ground = await task.value
        // Try again next time.
        if ground == nil { grounds.removeAll { $0.name == name } }
        return ground
    }

    private static func load(_ center: ParkCoordinate, from source: ParkPhotoSource, name: String) async -> ParkGround? {
        let folder = URL.cachesDirectory.appending(path: "ParkPhotos")
        let photoURL = folder.appending(path: name + ".jpg"), terrainURL = folder.appending(path: name + ".png")
        do {
            let saved = try await StoreIO.runOffMain { () -> ParkGround? in
                removeExpired(in: folder, after: keepFor)
                guard let photo = read(photoURL), let terrain = read(terrainURL) else { return nil }
                return ground(photo: pixels(photo, side: photoPixels), terrain: pixels(terrain, side: terrainPixels))
            }
            if let saved { return saved }
            async let photoShot = download(source.photoURL(center: center, sideMeters: sideMeters, pixels: photoPixels))
            async let mapShot = download(source.waterURL(center: center, sideMeters: sideMeters, pixels: terrainPixels))
            guard let photo = try await photoShot, let map = try await mapShot else { return nil }
            return try await StoreIO.runOffMain {
                guard let terrain = ParkTerrain(
                    photo: pixels(photo, side: terrainPixels), map: pixels(map, side: terrainPixels),
                    side: terrainPixels, sideMeters: sideMeters
                ) else { return nil }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                write(photo, to: photoURL, as: .jpeg)
                if let picture = image(terrain.rgba, side: terrainPixels) { write(picture, to: terrainURL, as: .png) }
                return ground(photo: pixels(photo, side: photoPixels), terrain: terrain.rgba)
            }
        } catch {
            WakeLog.error(.ui, "park photo: \(error.localizedDescription)")
            return nil
        }
    }

    private static func download(_ url: URL?) async throws -> CGImage? {
        guard let url else { return nil }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 30))
        guard (response as? HTTPURLResponse)?.statusCode == 200, let image = decoded(CGImageSourceCreateWithData(data as CFData, nil)) else {
            throw URLError(.badServerResponse)
        }
        return image
    }

    private nonisolated static func ground(photo: [UInt8], terrain: [UInt8]) -> ParkGround? {
        guard let renderer = ParkRenderer.shared,
              let photo = renderer.texture(photo, side: photoPixels),
              let terrain = renderer.texture(terrain, side: terrainPixels) else { return nil }
        return ParkGround(photo: photo, terrain: terrain)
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

    private nonisolated static func image(_ pixels: [UInt8], side: Int) -> CGImage? {
        var pixels = pixels
        return pixels.withUnsafeMutableBytes { context($0.baseAddress, side: side)?.makeImage() }
    }

    private nonisolated static func context(_ data: UnsafeMutableRawPointer?, side: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: data, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
    }

    private nonisolated static func read(_ url: URL) -> CGImage? {
        decoded(CGImageSourceCreateWithURL(url as CFURL, nil))
    }

    private nonisolated static func decoded(_ source: CGImageSource?) -> CGImage? {
        source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    private nonisolated static func write(_ image: CGImage, to url: URL, as type: UTType) {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    private nonisolated static func removeExpired(in folder: URL, after age: TimeInterval) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let changed, Date.now.timeIntervalSince(changed) > age { try? FileManager.default.removeItem(at: file) }
        }
    }
}
