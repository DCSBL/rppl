import CoreGraphics
import Foundation
import ImageIO
import RpplCore
import UniformTypeIdentifiers

/// The pictures of the logbook cards. Kept on disk too, so the logbook opens with its parks in place instead of
/// drawing them one by one.
final class ParkStills {
    static let shared = ParkStills()

    nonisolated struct Key: Hashable, Sendable {
        let sessionId: String
        /// In pixels.
        let width: Int
        let height: Int

        var name: String { "\(sessionId)-\(width)x\(height)" }
    }

    final class Still {
        let image: CGImage
        /// Tells whether the picture still is what it should be: another lap, park or weather makes another one.
        let fingerprint: String

        init(image: CGImage, fingerprint: String) {
            self.image = image
            self.fingerprint = fingerprint
        }
    }

    private let memory = NSCache<NSString, Still>()

    private init() { memory.totalCostLimit = 96 * 1_024 * 1_024 }

    func known(_ key: Key) -> Still? { memory.object(forKey: key.name as NSString) }

    /// The picture made for this card in an earlier run of the app, whether or not it is still right.
    func stored(_ key: Key) async -> CGImage? {
        guard let (image, fingerprint) = await Self.read(key) else { return nil }
        keep(image, fingerprint, key)
        return image
    }

    /// The right picture, drawn when there is none. Nil without a GPU.
    func still(_ request: ParkRequest, key: Key) async -> CGImage? {
        let fingerprint = await Self.fingerprint(request)
        if let known = known(key), known.fingerprint == fingerprint { return known.image }
        guard let ground = await ParkPhotos.shared.ground(for: request.park),
              let image = await request.image(on: ground, scale: Double(key.width) / request.size.x) else { return nil }
        keep(image, fingerprint, key)
        Task(priority: .utility) { await Self.write(image, fingerprint, key) }
        return image
    }

    private func keep(_ image: CGImage, _ fingerprint: String, _ key: Key) {
        memory.setObject(Still(image: image, fingerprint: fingerprint), forKey: key.name as NSString, cost: image.bytesPerRow * image.height)
    }

    // MARK: Disk

    /// `<session>-<size>_<fingerprint>.heic`, in a folder for this build of the app: another build may draw differently.
    private nonisolated static let folder: URL = {
        let caches = URL.cachesDirectory.appending(path: "ParkStills")
        let built = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        let name = String(Int(built?.timeIntervalSince1970 ?? 0)), files = FileManager.default
        for old in (try? files.contentsOfDirectory(atPath: caches.path)) ?? [] where old != name {
            try? files.removeItem(at: caches.appending(path: old))
        }
        let folder = caches.appending(path: name)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private nonisolated static func files(_ key: Key) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(key.name + "_") }.map { folder.appending(path: $0) }
    }

    @concurrent private nonisolated static func fingerprint(_ request: ParkRequest) async -> String {
        String(ParkDataHash.sha256Hex(Data(String(describing: request).utf8)).prefix(16))
    }

    @concurrent private nonisolated static func read(_ key: Key) async -> (CGImage, String)? {
        guard let file = files(key).first, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let fingerprint = file.deletingPathExtension().lastPathComponent.split(separator: "_").last else { return nil }
        return (image, String(fingerprint))
    }

    @concurrent private nonisolated static func write(_ image: CGImage, _ fingerprint: String, _ key: Key) async {
        for old in files(key) { try? FileManager.default.removeItem(at: old) }
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return }
        do {
            try (data as Data).write(to: folder.appending(path: "\(key.name)_\(fingerprint).heic"), options: .atomic)
        } catch {
            WakeLog.debug(.ui, "park still: \(error.localizedDescription)")
        }
    }
}
