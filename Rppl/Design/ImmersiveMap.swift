import SwiftUI

/// Size of an immersive map header. The map is as tall as `mapHeight` from the top of the window (it draws under
/// the status and navigation bars); the scrolling content starts `spacerHeight` further down, right below it.
/// The height depends on the window and the accessibility tier, never on how much text the content has, so
/// growing text cannot push into the map.
struct ImmersiveMapMetrics: Equatable {
    var mapHeight: CGFloat
    var topInset: CGFloat

    /// The first thing in the scroll content: leaves the map visible and is what a tap on the map hits.
    var spacerHeight: CGFloat { max(0, mapHeight - topInset) }

    static let minimumHeight: CGFloat = 220

    static func resolve(windowHeight: CGFloat, topInset: CGFloat, largeText: Bool) -> Self {
        let height = largeText
            ? min(max(windowHeight * 0.35, minimumHeight), 300)
            : min(max(windowHeight * 0.45, minimumHeight), 420)
        return Self(mapHeight: height, topInset: topInset)
    }
}

/// A full-bleed map behind a scrolling screen, like Apple's Workout app. The map stays at the top; `content` (a
/// `ScrollView`) starts with `metrics.spacerHeight` of empty space and slides over the map when it scrolls.
/// Back and other buttons stay in the navigation bar, so nothing overlays the content. The map fades into
/// the backdrop at its bottom edge (not at accessibility text sizes from AX3) and dims while content covers it.
struct ImmersiveMapScaffold<MapContent: View, Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var scrolled: CGFloat = 0
    @ViewBuilder let map: () -> MapContent
    @ViewBuilder let content: (ImmersiveMapMetrics) -> Content

    var body: some View {
        GeometryReader { proxy in
            let metrics = ImmersiveMapMetrics.resolve(
                windowHeight: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom,
                topInset: proxy.safeAreaInsets.top,
                largeText: dynamicTypeSize.isAccessibilitySize
            )
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    mapLayer(metrics)
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea(edges: .top)
                content(metrics)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top
                    } action: { _, offset in
                        scrolled = offset
                    }
            }
        }
    }

    private func mapLayer(_ metrics: ImmersiveMapMetrics) -> some View {
        map()
            .frame(height: metrics.mapHeight)
            .overlay {
                Color.rpplBackdropBottom
                    .opacity(0.8 * min(1, max(0, scrolled / max(metrics.spacerHeight, 1))))
                    .allowsHitTesting(false)
            }
            .mask {
                if dynamicTypeSize.hidesDecoration {
                    Rectangle()
                } else {
                    LinearGradient(
                        stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
    }
}
