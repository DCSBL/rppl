import CoreGraphics
import Foundation
import ImageIO
import RpplCore
import UniformTypeIdentifiers

/// The pictures of the logbook cards, and the first moment of the screens behind them. Kept on disk too, so the logbook
/// opens with its parks in place instead of drawing them one by one. A picture of another build of the app shows until
/// its card has drawn a new one; what was not looked at on thirty days that the app was used goes.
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
    func stored(_ key: Key) async -> Still? {
        if let known = known(key) { return known }
        guard let stored = await Self.read(key.name + "_").first else { return nil }
        return keep(stored.image, stored.fingerprint, key)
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

    /// The right picture, drawn when there is none. Nil without a GPU. `fingerprint` is that of what the request was made
    /// from, for whoever can tell without the request.
    func still(_ request: ParkRequest, key: Key, fingerprint given: String? = nil) async -> CGImage? {
        let fingerprint: String
        if let given {
            fingerprint = given
        } else {
            fingerprint = await Self.fingerprint(String(describing: request))
        }
        if let known = known(key), known.fingerprint == fingerprint { return known.image }
        guard let ground = await ParkPhotos.shared.ground(for: request.park),
              let image = await request.image(on: ground, scale: Double(key.width) / request.size.x) else { return nil }
        keep(image, fingerprint, key)
        Task(priority: .utility) { await Self.write(image, fingerprint, key) }
        return image
    }

    @discardableResult private func keep(_ image: CGImage, _ fingerprint: String, _ key: Key) -> Still {
        let still = Still(image: image, fingerprint: fingerprint)
        memory.setObject(still, forKey: key.name as NSString, cost: image.bytesPerRow * image.height)
        latest[key.sessionId] = key
        return still
    }

    // MARK: Disk

    /// When this build of the app was made: another build may draw differently, so its pictures are drawn again.
    private nonisolated static let build: String = {
        let made = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return String(Int(made?.timeIntervalSince1970 ?? 0))
    }()

    /// Days of use a picture stays without being looked at. A session of months ago may take a moment when it is opened
    /// again.
    private nonisolated static let keepDays = 30

    /// How many days the app has been used with park pictures, today included. Pictures age by these and not by the
    /// calendar: after a month away nothing has been passed over, so nothing goes.
    private nonisolated static let useDay: Int = {
        let defaults = UserDefaults.standard, dayKey = "rppl.parkStills.useDay", dateKey = "rppl.parkStills.useDate"
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSinceReferenceDate
        var day = defaults.integer(forKey: dayKey)
        if day == 0 || defaults.double(forKey: dateKey) != today {
            day += 1
            defaults.set(day, forKey: dayKey)
            defaults.set(today, forKey: dateKey)
        }
        return day
    }()

    /// The date a file gets for a day of use: files have no other place to keep a number.
    private nonisolated static func date(ofUseDay day: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(day) * 86_400) }
    /// Sizes kept of one session: upright and on its side, folded and unfolded.
    private nonisolated static let keepSizes = 4

    /// `<session>-<size>_<fingerprint>.heic`. Its date stands for the day of use it was last looked at.
    private nonisolated static let folder: URL = {
        let caches = URL.cachesDirectory.appending(path: "ParkStills"), name = "kept", files = FileManager.default
        // Earlier versions kept a folder for every build, or dated their files by the calendar.
        for old in (try? files.contentsOfDirectory(atPath: caches.path)) ?? [] where old != name {
            try? files.removeItem(at: caches.appending(path: old))
        }
        let folder = caches.appending(path: name)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let limit = date(ofUseDay: useDay - keepDays)
        for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where lastLooked(file) < limit {
            try? files.removeItem(at: file)
        }
        return folder
    }()

    private nonisolated static func markLooked(_ file: URL) {
        try? FileManager.default.setAttributes([.modificationDate: date(ofUseDay: useDay)], ofItemAtPath: file.path)
    }

    private nonisolated static func lastLooked(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    private nonisolated struct Stored: Sendable {
        let fingerprint: String
        let image: CGImage
    }

    private nonisolated static func files(_ prefix: String) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(prefix) }.map { folder.appending(path: $0) }
    }

    /// Tells pictures apart by what they were made from, which `text` describes, and by the build that drew them.
    @concurrent nonisolated static func fingerprint(_ text: String) async -> String {
        String(ParkDataHash.sha256Hex(Data((build + text).utf8)).prefix(16))
    }

    private nonisolated static let encoding = DispatchQueue(label: "nl.dcsbl.rppl.heic", qos: .utility)

    /// One picture at a time and not on the threads of Swift tasks: the encoder waits for threads of its own, and with a
    /// few of them waiting there none is left. Then every task in the app stops.
    nonisolated static func heic(_ image: CGImage) async -> Data? {
        await withCheckedContinuation { done in
            encoding.async { done.resume(returning: encoded(image)) }
        }
    }

    private nonisolated static func encoded(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }

    @concurrent private nonisolated static func read(_ prefix: String) async -> [Stored] {
        files(prefix).compactMap { file in
            let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard let fingerprint = parts.last,
                  let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            else { return nil }
            markLooked(file)
            return Stored(fingerprint: String(fingerprint), image: image)
        }
    }

    @concurrent private nonisolated static func write(_ image: CGImage, _ fingerprint: String, _ key: Key) async {
        for old in files(key.name + "_") { try? FileManager.default.removeItem(at: old) }
        // The sizes it was looked at longest ago make room.
        let sizes = files(key.sessionId + "-").sorted { lastLooked($0) > lastLooked($1) }
        for old in sizes.dropFirst(keepSizes - 1) { try? FileManager.default.removeItem(at: old) }
        guard let data = await heic(image) else { return }
        do {
            let file = folder.appending(path: "\(key.name)_\(fingerprint).heic")
            try data.write(to: file, options: .atomic)
            markLooked(file)
        } catch {
            WakeLog.debug(.ui, "park still: \(error.localizedDescription)")
        }
    }
}
