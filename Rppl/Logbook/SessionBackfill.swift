import Foundation
import RpplCore

/// One-time catch-up for sessions that never got air weather or a water estimate (older sessions,
/// sessions logged before the water setting was on). Each session gets one answer per kind, ever: it is
/// remembered whether it held data or not, so WeatherKit is never hit twice for it. A weather request that fails
/// (no internet) is tried again at a later launch, a few times at most, and ends the lookups of this launch.
/// Weather that misses something, such as the clouds before they were stored, only gets what is missing.
@MainActor
enum SessionBackfill {
    /// Failed requests per session; `maximumTries` once answered. A new name asks once more for every session, as
    /// for the visibility.
    private static let weatherKey = "rppl.backfill.fogTries2"
    private static let maximumTries = 5
    private static let waterKey = "rppl.backfill.waterAttempted"
    private static var isRunning = false
    private static var hasFailed = false

    static func run(store: SessionFileStore, entries: [SessionEntry], parks: [Park]) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }

        var weatherTries = UserDefaults.standard.dictionary(forKey: weatherKey) as? [String: Int] ?? [:]
        var waterDone = Set(UserDefaults.standard.stringArray(forKey: waterKey) ?? [])
        var changed = false

        for entry in entries {
            let manifest = entry.manifest
            let id = manifest.sessionId
            guard let end = manifest.endedAt, end < .now else { continue }
            let park = manifest.parkId.flatMap { id in parks.first { $0.id == id } }

            let spot = manifest.manual?.location ?? entry.center ?? park?.location
            if !hasFailed, let spot, manifest.weather.map { !$0.isComplete || $0.mayHideFog } ?? true, weatherTries[id, default: 0] < maximumTries {
                do {
                    let past = try await ManualSessionWeather.fetch(at: spot, from: manifest.startedAt, to: end)
                    weatherTries[id] = maximumTries
                    if let past {
                        let weather = manifest.weather?.withWorseVisibility(from: past) ?? past
                        try? await StoreIO.runOffMain { try store.updateWeather(weather, sessionId: id) }
                        changed = true
                    }
                } catch {
                    weatherTries[id, default: 0] += 1
                    hasFailed = true
                }
                UserDefaults.standard.set(weatherTries, forKey: weatherKey)
            }

            let waterEnabled = UserDefaults.standard.bool(forKey: AppSettingsKey.parkWaterTemperatureEnabled)
            if let stats = entry.stats, !waterDone.contains(id), park?.waterTemperature != nil, waterEnabled,
               stats.averageWaterTemperatureCelsius == nil, manifest.waterTemperatureEstimate == nil {
                waterDone.insert(id)
                UserDefaults.standard.set(Array(waterDone), forKey: waterKey)
                if await SessionWaterEstimate.fetchIfNeeded(store: store, manifest: manifest, stats: stats, park: park) != nil {
                    changed = true
                }
            }
        }
        if changed { PhoneConnectivityService.shared.bumpSessionsRevision() }
    }
}
