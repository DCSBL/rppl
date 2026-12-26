import RpplCore
import SwiftUI

extension EnvironmentValues {
    /// Content stands straight on a `PaintedSky`: text and icons are white. `rpplTileChrome` switches it off again.
    @Entry var isOnPaintedSky = false
}

/// The sky and water of a session with its average lap on the water, behind the text of a card or a screen.
/// Header text stands above the horizon; the painting darkens itself where text goes.
struct PaintedSky: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let scene: SkyScene
    /// Bottom of the header text, from the top of this view.
    let headerBottom: CGFloat
    /// Height of the open water between the horizon and the content below it.
    let waterHeight: CGFloat
    var lap: AverageLap?

    @State private var picture: SkyPicture?

    /// Room between the header text and the horizon.
    private static let horizonGap: CGFloat = 10

    /// Space the content leaves between its header and what follows, so that it starts where the open water ends.
    static func gap(waterHeight: CGFloat) -> CGFloat { horizonGap + waterHeight }

    var body: some View {
        GeometryReader { proxy in
            let horizon = headerBottom + Self.horizonGap
            let request = SkyPictureRequest(scene: scene, layout: SkyLayout(
                width: proxy.size.width.rounded(),
                height: proxy.size.height.rounded(),
                horizon: horizon.rounded(),
                headerBottom: headerBottom.rounded(),
                footerTop: (horizon + waterHeight).rounded()
            ))
            let shown = isPlain ? nil : SkyPictures.shared.cached(request) ?? picture
            ZStack(alignment: .topLeading) {
                if isPlain {
                    colors.last
                } else if let shown {
                    Image(decorative: shown.image, scale: 1)
                        .resizable()
                        .transition(.opacity)
                } else {
                    placeholder
                }
                if isPlain || shown != nil {
                    if let lap, !dynamicTypeSize.hidesDecoration {
                        AverageLapLine(points: lap.onWater, tone: shown?.lineTone ?? .light)
                            .frame(
                                width: min(proxy.size.width * 0.82, waterHeight * 4.2),
                                height: waterHeight * 0.65
                            )
                            .frame(width: proxy.size.width)
                            .offset(y: horizon + waterHeight * 0.2)
                            .transition(.opacity)
                    }
                }
            }
            .task(id: isPlain ? nil : request) {
                guard !isPlain, request.layout.width > 0, request.layout.height > 0 else { return }
                let painted = await SkyPictures.shared.picture(request)
                guard !Task.isCancelled, let painted else { return }
                withRpplAnimation(.easeOut(duration: 0.3)) { picture = painted }
            }
        }
        .accessibilityHidden(true)
    }

    /// One dark colour instead of the painting, for whoever asked for less behind text. The lap stays.
    private var isPlain: Bool { reduceTransparency || contrast == .increased }

    private var colors: [Color] {
        SkyPainter.gradient(scene).map { Color(red: $0.x, green: $0.y, blue: $0.z) }
    }

    private var placeholder: some View {
        LinearGradient(
            colors: colors,
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(Color.black.opacity(0.35))
    }
}

/// The average lap lying flat on the water.
private struct AverageLapLine: View {
    let points: [SIMD2<Double>]
    let tone: SkyPainting.LineTone

    var body: some View {
        GeometryReader { proxy in
            let line = Path { path in
                path.addLines(points.map { CGPoint(x: $0.x * proxy.size.width, y: $0.y * proxy.size.height) })
                path.closeSubpath()
            }
            line.stroke(color.opacity(0.18), style: StrokeStyle(lineWidth: 9, lineJoin: .round))
            line.stroke(color, style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
        }
    }

    private var color: Color {
        switch tone {
        case .light: Color(red: 1, green: 0.984, blue: 0.925)
        case .warm: Color(red: 1, green: 0.89, blue: 0.702)
        case .dark: Color(red: 0.008, green: 0.227, blue: 0.322)
        }
    }
}

struct SkyPictureRequest: Hashable {
    let scene: SkyScene
    let layout: SkyLayout
}

/// A painting ready to show.
final class SkyPicture {
    let image: CGImage
    let lineTone: SkyPainting.LineTone

    init?(_ painting: SkyPainting) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(painting.rgba) as CFData),
              let image = CGImage(
                width: painting.width,
                height: painting.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: painting.width * 4,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }
        self.image = image
        lineTone = painting.lineTone
    }
}

/// Paintings made so far, so a card that scrolls back does not paint again.
final class SkyPictures {
    static let shared = SkyPictures()

    private let cache = NSCache<NSNumber, SkyPicture>()

    private init() {
        cache.totalCostLimit = 48 * 1_024 * 1_024
    }

    func cached(_ request: SkyPictureRequest) -> SkyPicture? {
        cache.object(forKey: request.hashValue as NSNumber)
    }

    func picture(_ request: SkyPictureRequest) async -> SkyPicture? {
        if let cached = cached(request) { return cached }
        let scene = request.scene, layout = request.layout
        let painting = try? await StoreIO.runOffMain { SkyPainter.paint(scene, layout: layout) }
        guard let painting, let picture = SkyPicture(painting) else { return nil }
        cache.setObject(picture, forKey: request.hashValue as NSNumber, cost: painting.rgba.count)
        return picture
    }
}

/// Average laps worked out so far, by session: the logbook card and the session detail draw the same one.
final class AverageLaps {
    static let shared = AverageLaps()

    private var laps: [String: AverageLap?] = [:]

    /// Nil without a full lap. `locations` is only read the first time.
    func lap(
        sessionId: String,
        sets: [SetSegmentStats],
        locations: @Sendable @escaping () throws -> [LocationSample]
    ) async -> AverageLap? {
        if let known = laps[sessionId] { return known }
        do {
            let lap = try await StoreIO.runOffMain {
                AverageLap(tracks: SetLocationFilter.tracks(from: try locations(), sets: sets).map { $0.map(MapCoordinate.init) })
            }
            laps[sessionId] = .some(lap)
            return lap
        } catch {
            WakeLog.debug(.ui, "average lap \(sessionId.prefix(8))…: \(error.localizedDescription)")
            return nil
        }
    }
}

extension SkyScene {
    /// Nil without stored weather or a known place: nothing to paint from.
    init?(manifest: SessionManifest, endedAt: Date?, place: ParkCoordinate?) {
        guard let weather = manifest.weather, let place = manifest.manual?.location ?? place else { return nil }
        self.init(
            startedAt: manifest.startedAt,
            endedAt: manifest.endedAt ?? endedAt ?? manifest.startedAt,
            latitude: place.lat,
            longitude: place.lon,
            weather: weather
        )
    }
}

/// A scrolling screen in front of its session's painted sky. The painting stays put and blurs while content
/// scrolls over it (no blur with Reduce Motion); the first `headerHeight` points of the content are the text above the horizon.
struct PaintedSkyScaffold<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrolled: CGFloat = 0
    /// Nil while loading: the backdrop shows.
    let scene: SkyScene?
    let headerHeight: CGFloat
    let waterHeight: CGFloat
    let lap: AverageLap?
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let progress = min(1, max(0, scrolled / max(headerHeight + waterHeight, 1)))
            ZStack {
                if let scene, headerHeight > 0 {
                    PaintedSky(
                        scene: scene,
                        headerBottom: proxy.safeAreaInsets.top + headerHeight,
                        waterHeight: waterHeight,
                        lap: lap
                    )
                    .blur(radius: reduceMotion ? 0 : 14 * progress, opaque: true)
                    // Section titles pass over the lightest part of the painting.
                    .overlay(Color.black.opacity(0.3 * progress))
                    .ignoresSafeArea()
                }
                content
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top
                    } action: { _, offset in
                        scrolled = offset
                    }
            }
        }
    }
}

/// The navigation bar over a painted sky: white status bar and, once the big title scrolled away, the place.
struct PaintedSkyBar: ViewModifier {
    /// Nil while there is no painting: the bar stays as it is.
    let title: String?
    let isTitleShown: Bool

    func body(content: Content) -> some View {
        content
            .toolbarColorScheme(title == nil ? nil : .dark, for: .navigationBar)
            .toolbar {
                if let title {
                    ToolbarItem(placement: .principal) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .opacity(isTitleShown ? 1 : 0)
                            .rpplAnimation(.easeOut(duration: 0.2), value: isTitleShown)
                            .accessibilityHidden(!isTitleShown)
                    }
                }
            }
    }
}
