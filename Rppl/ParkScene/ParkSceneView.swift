import RpplCore
import SwiftUI

extension EnvironmentValues {
    /// Content stands straight on a `ParkSceneView`: text and icons are white. `rpplTileChrome` switches it off again.
    @Entry var isOnParkScene = false
}

/// The park of a session in the weather it had, behind the text of a card or a screen: the aerial photo seen at a
/// slant, with towers, cable and average lap standing on it. Darkens itself where text goes.
struct ParkSceneView: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    /// The session whose park this is; its last picture shows until this one is ready.
    let sessionId: String
    /// Nil until the lap and the park are known.
    let park: ParkScene?
    let sky: SkyScene
    /// Bottom of the header text, from the top of this view.
    let headerBottom: CGFloat
    /// Height of the open part between the header and the content below it.
    let parkHeight: CGFloat
    /// Room at the sides that buttons and clock take.
    var insets = EdgeInsets()
    /// What moves the park of a whole screen; a card without it is a still.
    var motion: ParkMotion?

    /// A card's picture.
    @State private var still: CGImage?
    /// The park of a whole screen.
    @State private var stage: ParkStage?

    var body: some View {
        GeometryReader { proxy in
            let request = park.map { makeRequest($0, size: proxy.size) }
            ZStack {
                backdrop
                if isPlain {
                    if let request, !dynamicTypeSize.hidesDecoration { ParkLapLine(camera: request.camera, lap: request.park.lap) }
                } else if motion == nil {
                    if let image = still ?? ParkStills.shared.known(key(proxy.size))?.image {
                        Image(decorative: image, scale: displayScale).resizable().transition(.opacity)
                    }
                } else if let stage {
                    ParkMetalView(stage: stage, motion: motion, scale: displayScale, reduceMotion: reduceMotion)
                        .transition(.opacity)
                }
            }
            .task(id: Run(request: request, size: proxy.size, isPlain: isPlain)) {
                guard !isPlain, proxy.size.width > 0, proxy.size.height > 0 else { return }
                if motion == nil {
                    await loadStill(request, key: key(proxy.size))
                } else if let request, stage?.request != request, let ground = await ParkPhotos.shared.ground(for: request.park) {
                    let camera = await request.preparedCamera()
                    guard !Task.isCancelled else { return }
                    withRpplAnimation(stage == nil ? .easeOut(duration: 0.3) : nil) {
                        stage = ParkStage(request: request, camera: camera, ground: ground)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private struct Run: Equatable {
        let request: ParkRequest?
        let size: CGSize
        let isPlain: Bool
    }

    /// One dark colour with only the lap, for whoever asked for less behind text.
    private var isPlain: Bool { reduceTransparency || contrast == .increased }

    private var backdrop: Color {
        let color = ParkLight(sky).backdrop
        return Color(.sRGBLinear, red: color.x, green: color.y, blue: color.z)
    }

    private func key(_ size: CGSize) -> ParkStills.Key {
        ParkStills.Key(sessionId: sessionId, width: Int(size.width * displayScale), height: Int(size.height * displayScale))
    }

    private func makeRequest(_ park: ParkScene, size: CGSize) -> ParkRequest {
        ParkRequest(
            park: park, sky: sky, size: SIMD2(size.width.rounded(), size.height.rounded()),
            zones: ParkTextZones(
                headerBottom: headerBottom.rounded(), footerTop: (headerBottom + parkHeight).rounded(),
                leading: insets.leading.rounded(), trailing: insets.trailing.rounded()
            ),
            hasPark: !dynamicTypeSize.hidesDecoration
        )
    }

    private func loadStill(_ request: ParkRequest?, key: ParkStills.Key) async {
        // The picture of last time first: the lap takes a moment to work out.
        if still == nil, ParkStills.shared.known(key) == nil, let stored = await ParkStills.shared.stored(key) {
            guard !Task.isCancelled else { return }
            // At once: the card should look as if it was always there.
            still = stored
        }
        guard let request, let image = await ParkStills.shared.still(request, key: key), !Task.isCancelled, image !== still else { return }
        withRpplAnimation(.easeOut(duration: 0.3)) { still = image }
    }
}

/// The lap alone, on a plain colour.
private struct ParkLapLine: View {
    let camera: ParkCamera
    let lap: [SIMD2<Double>]

    var body: some View {
        Path { path in
            path.addLines(lap.map { point in
                let place = camera.project(SIMD3(point, 0)).point
                return CGPoint(x: place.x, y: place.y)
            })
            path.closeSubpath()
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
    }
}

nonisolated struct ParkRequest: Hashable, Sendable {
    let park: ParkScene
    let sky: SkyScene
    let size: SIMD2<Double>
    let zones: ParkTextZones
    /// False at the largest text sizes: no lap, towers or weather in what little is open.
    var hasPark = true

    /// The ground is a photo: more pixels than this show nothing new.
    static let groundScale = 2.0

    /// The session's own view. Tries every side of the park, so work it out once.
    var camera: ParkCamera { ParkCamera(scene: park, sky: sky, size: size, zones: zones) }

    @concurrent func preparedCamera() async -> ParkCamera { camera }

    /// The moment a still shows, another one for every session.
    var stillTime: Double { 40 + Double(sky.seed % 97) }

    /// `ground` is how many pixels a point the ground gets. `blur` in points, `dim` 0...1: for content that scrolls over it.
    func moment(
        camera: ParkCamera, time: Double, scale: Double, ground: Double = groundScale, blur: Double = 0, dim: Double = 0
    ) -> ParkRenderer.Moment {
        ParkRenderer.Moment(
            uniforms: ParkUniforms.values(
                camera: camera, sky: sky, zones: zones, pixelsPerPoint: ground, time: time,
                photoMeters: ParkPhotos.sideMeters, wideMeters: ParkPhotos.wideMeters, screenScale: scale, blur: blur, dim: dim
            ),
            corners: hasPark ? ParkDrawing(scene: park, sky: sky, camera: camera, zones: zones, time: time, blur: blur).corners : []
        )
    }

    @concurrent func image(on ground: ParkGround, scale: Double) async -> CGImage? {
        await ParkRenderer.shared?.image(
            ground, moment: moment(camera: camera, time: stillTime, scale: scale),
            ground: SIMD2(Int(size.x * Self.groundScale), Int(size.y * Self.groundScale)),
            width: Int(size.x * scale), height: Int(size.y * scale)
        )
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

/// A scrolling screen in front of its session's park. The park stays put and blurs while content scrolls over it
/// (no blur with Reduce Motion); the first `headerHeight` points of the content are the text above it. Content gives the
/// open part `parkTurnArea()`, so a finger turns the park.
struct ParkSceneScaffold<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var motion = ParkMotion()
    @State private var rest: Rest?
    let sessionId: String
    /// Nil while loading: the backdrop shows.
    let sky: SkyScene?
    let park: ParkScene?
    let headerHeight: CGFloat
    let parkHeight: CGFloat
    /// The bar has its own title and is taller for it.
    let isTitleShown: Bool
    /// The park slowly sweeps from side to side by itself, for a screen about the park rather than one of its sessions.
    var flies = false
    @ViewBuilder let content: Content

    /// The screen before anything scrolled. A bar that grows halfway must not move the park.
    private struct Rest: Equatable {
        let size: CGSize
        let insets: EdgeInsets
    }

    var body: some View {
        GeometryReader { proxy in
            let now = Rest(size: proxy.size, insets: proxy.safeAreaInsets)
            let rest = rest ?? now
            ZStack {
                if let sky, headerHeight > 0 {
                    ParkSceneView(
                        sessionId: sessionId,
                        park: park,
                        sky: sky,
                        headerBottom: rest.insets.top + headerHeight,
                        parkHeight: parkHeight,
                        insets: rest.insets,
                        motion: motion
                    )
                    .ignoresSafeArea()
                }
                content
                    .environment(motion)
                    // White text and dark glass tiles, whatever the phone's own appearance.
                    .environment(\.colorScheme, sky == nil ? colorScheme : .dark)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                        motion.scrolled = offset + rest.insets.top
                    }
            }
            .onChange(of: flies, initial: true) { motion.flies = flies }
            .onChange(of: now, initial: true) {
                if !isTitleShown || self.rest?.size != now.size { self.rest = now }
            }
        }
    }
}

/// The navigation bar over a park scene: white clock and title, and glass once the big title scrolled away.
struct ParkSceneBar: ViewModifier {
    /// False while there is no scene: the bar stays as it is.
    let isOnPark: Bool
    let isTitleShown: Bool

    func body(content: Content) -> some View {
        content
            // Without a visible background the system ignores the colour scheme, and the clock stays black.
            .toolbarBackgroundVisibility(isOnPark ? .visible : .automatic, for: .navigationBar)
            .toolbarBackground(isTitleShown ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), for: .navigationBar)
            .toolbarColorScheme(isOnPark ? .dark : nil, for: .navigationBar)
    }
}
