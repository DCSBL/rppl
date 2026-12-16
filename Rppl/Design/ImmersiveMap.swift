import SwiftUI

/// Size of an immersive map header. The map is as tall as `mapHeight` from the top of the window (it draws under
/// the status and navigation bars); the scrolling content starts `spacerHeight` further down, right below it.
/// The height depends on the window and the accessibility tier, never on how much text the content has, so
/// growing text cannot push into the map.
struct ImmersiveMapMetrics: Equatable {
    var mapHeight: CGFloat
    var topInset: CGFloat
    /// The map as MapKit draws it (full width, `mapHeight` tall) and the part of it a fitted track must stay out
    /// of: the bars, the fade strip and a margin. Given to the map instead of measured there, because a layout
    /// that respects the safe area reports the size without it, and a fit then zooms in too far.
    var fitViewport = MapViewport()

    /// The first thing in the scroll content: leaves the map visible and is what a tap on the map hits.
    var spacerHeight: CGFloat { max(0, mapHeight - topInset) }

    static let minimumHeight: CGFloat = 220

    /// Room kept between a fitted track (and its markers) and the edge of the part of the map the bars leave free.
    /// More at the bottom, where the Maps logo and the legal link sit.
    static let fitMargin: CGFloat = 32
    static let fitBottomMargin: CGFloat = 44

    /// Bottom strip of the map that fades into the backdrop. The map keeps it as its safe area, so the Maps logo,
    /// the legal link and a fitted track stay above it.
    var fadeHeight: CGFloat { min(max(mapHeight * 0.2, 44), 80) }

    func withFitViewport(_ viewport: MapViewport) -> Self {
        var copy = self
        copy.fitViewport = viewport
        return copy
    }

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
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var scrolled: CGFloat = 0
    @ViewBuilder let map: (ImmersiveMapMetrics) -> MapContent
    @ViewBuilder let content: (ImmersiveMapMetrics) -> Content

    var body: some View {
        GeometryReader { proxy in
            let safeArea = proxy.safeAreaInsets
            let base = ImmersiveMapMetrics.resolve(
                windowHeight: proxy.size.height + safeArea.top + safeArea.bottom,
                topInset: safeArea.top,
                largeText: dynamicTypeSize.isAccessibilitySize
            )
            let metrics = base.withFitViewport(fitViewport(base, proxy: proxy))
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    mapLayer(metrics, safeArea: proxy.safeAreaInsets)
                    Spacer(minLength: 0)
                }
                // The map draws to every edge (on iPhone Duo under the bar column too); what the bars cover
                // stays its safe area (`mapLayer`), so MapKit keeps the track and its labels clear of them.
                .ignoresSafeArea(edges: [.top, .horizontal])
                content(metrics)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top
                    } action: { _, offset in
                        scrolled = offset
                    }
            }
        }
    }

    /// 0 at rest, 1 once content covers most of the map.
    private func coverage(_ metrics: ImmersiveMapMetrics) -> Double {
        min(1, max(0, scrolled / max(metrics.spacerHeight * 0.6, 1)))
    }

    /// Scrolling blurs the map and fades it out completely: a half-visible map behind the tiles looks worse
    /// than none.
    private func fitViewport(_ metrics: ImmersiveMapMetrics, proxy: GeometryProxy) -> MapViewport {
        let safeArea = proxy.safeAreaInsets
        let margin = ImmersiveMapMetrics.fitMargin
        return MapViewport(
            size: CGSize(width: proxy.size.width + safeArea.leading + safeArea.trailing, height: metrics.mapHeight),
            safeArea: EdgeInsets(
                top: safeArea.top + margin,
                leading: safeArea.leading + margin,
                bottom: metrics.fadeHeight + ImmersiveMapMetrics.fitBottomMargin,
                trailing: safeArea.trailing + margin
            ),
            layoutDirection: layoutDirection
        )
    }

    private func mapLayer(_ metrics: ImmersiveMapMetrics, safeArea: EdgeInsets) -> some View {
        let progress = coverage(metrics)
        return map(metrics)
            .safeAreaPadding(EdgeInsets(
                top: safeArea.top,
                leading: safeArea.leading,
                bottom: metrics.fadeHeight,
                trailing: safeArea.trailing
            ))
            .frame(height: metrics.mapHeight)
            .mask {
                if dynamicTypeSize.hidesDecoration {
                    Rectangle()
                } else {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 1 - metrics.fadeHeight / metrics.mapHeight),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
            .blur(radius: 20 * progress)
            .opacity(1 - progress)
    }
}
