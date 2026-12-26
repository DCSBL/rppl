import SwiftUI

/// Asks once before the first aerial photo is downloaded, on the screen that would show it. Info has the switch.
struct ParkPhotosConsent: ViewModifier {
    @AppStorage(AppSettingsKey.parkPhotosEnabled) private var isEnabled = false
    @AppStorage(AppSettingsKey.didAskParkPhotosConsent) private var didAsk = false
    @State private var isAsking = false
    /// There is a photo to show here.
    let hasPhoto: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: hasPhoto && !isEnabled && !didAsk, initial: true) { _, needsAnswer in
                if needsAnswer { isAsking = true }
            }
            .alert("Show aerial photos?", isPresented: $isAsking) {
                Button("Turn on") {
                    didAsk = true
                    isEnabled = true
                }
                Button("Not now", role: .cancel) { didAsk = true }
            } message: {
                Text("Rppl fetches a photo of the park from PDOK, the map service of the Dutch government. PDOK can see your IP address and which park it is; your location and session are not sent. You can change this in Info.")
            }
    }
}
