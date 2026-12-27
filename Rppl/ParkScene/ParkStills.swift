import CoreGraphics
import Foundation
import ImageIO
import RpplCore
import UniformTypeIdentifiers

/// The pictures of the logbook cards, and the first moment of the screens behind them. Kept on disk too, so the logbook
/// opens with its parks in place instead of drawing them one by one.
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
    /// The last picture of every session, whatever its size.
    private var latest: [String: Key] = [:]

    private init() { memory.totalCostLimit = 96 * 1_024 * 1_024 }

    func known(_ key: Key) -> Still? { memory.object(forKey: key.name as NSString) }

    /// Any picture of this session, to stand in for one of the right size.
    func anyKnown(sessionId: String) -> CGImage? { latest[sessionId].flatMap(known)?.image }

    /// The picture made for this card in an earlier run of the app, whether or not it is still right.
    func stored(_ key: Key) async -> CGImage? {
        guard let stored = await Self.read(key.name + "_").first else { return nil }
        keep(stored.image, stored.fingerprint, key)
        return stored.image
    }

    /// Gets the stored pictures of the first cards ready before the logbook shows them. Never holds the logbook back for
    /// long: what comes later still shows up in its card.
    func prepare(sessionIds: [String]) async {
        var isReady = false
        Task {
            for sessionId in sessionIds {
                // One for every size the card had, such as upright and on its side.
                for stored in await Self.read(sessionId + "-") {
                    let key = Key(sessionId: sessionId, width: stored.image.width, height: stored.image.height)
                    if known(key) == nil { keep(stored.image, stored.fingerprint, key) }
                }
            }
            isReady = true
        }
        let limit = ContinuousClock.now + .milliseconds(300)
        while !isReady, ContinuousClock.now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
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
        latest[key.sessionId] = key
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

    private nonisolated struct Stored: Sendable {
        let fingerprint: String
        let image: CGImage
    }

    private nonisolated static func files(_ prefix: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) }.map { folder.appending(path: $0) }
    }

    @concurrent private nonisolated static func fingerprint(_ request: ParkRequest) async -> String {
        String(ParkDataHash.sha256Hex(Data(String(describing: request).utf8)).prefix(16))
    }

    @concurrent private nonisolated static func read(_ prefix: String) async -> [Stored] {
        files(prefix).compactMap { file in
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard let fingerprint = parts.last,
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { return nil }
            return Stored(fingerprint: String(fingerprint), image: image)
        }
    }

    @concurrent private nonisolated static func write(_ image: CGImage, _ fingerprint: String, _ key: Key) async {
        for old in files(key.name + "_") { try? FileManager.default.removeItem(at: old) }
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
