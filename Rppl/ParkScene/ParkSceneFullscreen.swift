import RpplCore
import SwiftUI

/// The park of a session or a park page on the whole screen: the same view with its tilt-shift lens and the parallax of
/// the phone's tilt, and a finger that turns it all the way round. Tilting the phone and looking from any side work as on
/// the screen it came from; the camera stays as low as there, so no horizon comes into view from any side.
struct ParkSceneFullscreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var motion = ParkMotion()
    let sessionId: String
    let sky: SkyScene
    let park: ParkScene

    var body: some View {
        GeometryReader { proxy in
            let tall = proxy.size.height
            ZStack {
                ParkSceneView(
                    sessionId: sessionId, park: park, sky: sky,
                    // The lens blurs what lies above and below this part, as on a screen with text.
                    headerBottom: (tall * 0.16).rounded(), parkHeight: (tall * 0.72).rounded(),
                    motion: motion, keepsStill: false
                )
                Color.clear.parkTurnAroundArea().simultaneousGesture(ParkZoomGesture(motion: motion))
            }
            .environment(motion)
        }
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel(String(localized: "Close"))
        }
        .overlay(alignment: .bottomTrailing) {
            if motion.isChanged {
                Button {
                    motion.reset = true
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(16)
                .accessibilityLabel(String(localized: "Reset view"))
                .transition(.opacity)
            }
        }
        .rpplAnimation(.easeOut(duration: 0.2), value: motion.isChanged)
        .statusBarHidden()
        .onAppear { motion.staysTurned = true }
        .accessibilityElement(children: .contain)
    }
}
