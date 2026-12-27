import SwiftUI
import RpplCore

@main
struct RpplApp: App {
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            WakeLog.debug(.lifecycle, "scenePhase → \(String(describing: phase))")
            if phase == .background, !UITestFixtures.isActive {
                Task { @MainActor in await ParkDataBackgroundRefresh.updateSchedule() }
            }
            if phase == .active, !UITestFixtures.isActive {
                LiveSessionController.shared.checkStillRunning()
                PhoneConnectivityService.shared.refreshSyncState()
                PhoneConnectivityService.shared.flushPendingAcks()
                Task { @MainActor in
                    await PhoneICloudDriveController.shared.refreshAvailability()
                    PhoneICloudDriveController.shared.applyPreferredRootIfNeeded(reason: "active")
                }
            }
        }
    }

    init() {
        WakeLog.enablePersistence(at: WakeLog.defaultHistoryURL)
        WakeLog.debug(.lifecycle, "RpplApp init")
        _ = TesterIdentity.resolve()
        // Large titles in the text colour of the content under them instead of plain black.
        UINavigationBar.appearance().largeTitleTextAttributes = [.foregroundColor: UIColor(Color.rpplText)]
        // .shared's own init() already calls activate(); don't double-activate WCSession here.
        _ = PhoneConnectivityService.shared
        // Loads a stored live session and hooks up the Live Activity's Next set button.
        _ = LiveSessionController.shared
        WatchLiveController.shared.register()
        ParkDataBackgroundRefresh.register()
        if UITestFixtures.isActive {
            UITestFixtures.seed()
        } else {
            PhoneICloudDriveController.shared.start()
        }
    }
}
