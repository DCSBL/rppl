import Foundation

/// Fetches a path relative to the distribution branch (`manifest.json`, `<id>.yaml`).
public protocol ParkDataFetching: Sendable {
    func fetch(_ path: String, maxBytes: Int) async throws -> Data
}

public enum ParkDataUpdateOutcome: Equatable, Sendable {
    case updated(dataVersion: Int)
    case alreadyCurrent(dataVersion: Int)
    /// The manifest's kill switch is on: bundled parks are shown.
    case disabled
    /// The data needs a newer app than this one.
    case appUpdateRequired
}

public struct ParkDataUpdater: Sendable {
    public let store: ParkDataStore
    public let appSchema: Int
    /// The photo of this name that came with the app.
    private let bundledPhoto: @Sendable (String) -> Data?

    public init(
        store: ParkDataStore, appSchema: Int = Park.currentVersion, bundledPhoto: @escaping @Sendable (String) -> Data? = { _ in nil }
    ) {
        self.store = store
        self.appSchema = appSchema
        self.bundledPhoto = bundledPhoto
    }

    /// Checks the manifest and installs new data when it differs from what is installed. Only
    /// files whose hash changed are downloaded. Throws without touching installed data on any failure.
    public func update(using fetcher: ParkDataFetching) async throws -> ParkDataUpdateOutcome {
        let manifestData = try await fetcher.fetch("manifest.json", maxBytes: ParkDataManifest.maxManifestBytes)
        let manifest = try ParkDataManifest.decode(manifestData)

        guard manifest.enabled else {
            try store.setEnabled(false)
            return .disabled
        }
        do {
            try manifest.validateHeader(appSchema: appSchema)
        } catch ParkDataError.appUpdateRequired {
            return .appUpdateRequired
        }

        if let pointer = store.pointer(), pointer.dataVersion == manifest.dataVersion, store.installedDirectory() != nil {
            try store.setEnabled(true)
            return .alreadyCurrent(dataVersion: manifest.dataVersion)
        }

        var files: [String: Data] = [:]
        for entry in manifest.parks {
            if let local = store.installedFile(entry.file), ParkDataHash.sha256Hex(local) == entry.sha256.lowercased() {
                files[entry.file] = local
            } else {
                files[entry.file] = try await fetcher.fetch(entry.file, maxBytes: ParkDataManifest.maxParkFileBytes)
            }
        }
        // Before the parks switch over: a new cable never shows up without its photo.
        let photos = manifest.photos ?? []
        for photo in photos { try await update(photo, using: fetcher) }
        try store.install(manifest: manifest, files: files)
        store.removePhotos(except: Set(photos.map(\.file)))
        return .updated(dataVersion: manifest.dataVersion)
    }

    private func update(_ photo: ParkDataManifest.Photo, using fetcher: ParkDataFetching) async throws {
        let wanted = photo.sha256.lowercased()
        // What was downloaded wins over what came with the app, so that has to be right too.
        if let known = store.photo(photo.file) ?? bundledPhoto(photo.file), ParkDataHash.sha256Hex(known) == wanted { return }
        let data = try await fetcher.fetch(photo.file, maxBytes: ParkDataManifest.maxPhotoBytes)
        guard ParkDataHash.sha256Hex(data) == wanted else { throw ParkDataError.hashMismatch(photo.file) }
        try store.save(photo: data, as: photo.file)
    }
}
