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
    /// Nil while a screen loads: only an earlier picture shows.
    let sky: SkyScene?
    /// Bottom of the header text, from the top of this view.
    let headerBottom: CGFloat
    /// Height of the open part between the header and the content below it.
    let parkHeight: CGFloat
    /// Room at the sides that buttons and clock take.
    var insets = EdgeInsets()
    /// What moves the park of a whole screen; a card without it is a still.
    var motion: ParkMotion?
    /// Describes all the park of a card is made from. With it the card can leave `park` nil, which takes long to work
    /// out, until `needsPark` says its stored picture is missing or no longer right.
    var stamp: (() -> String)?
    /// False for a view that only shows for a while, which would fill the disk with pictures nobody opens again.
    var keepsStill = true
    var needsPark: (() -> Void)?

    /// The picture of a card, or of a screen until its park moves.
    @State private var still: CGImage?
    /// The park of a whole screen.
    @State private var stage: ParkStage?
    @State private var loading: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let request = park.flatMap { makeRequest($0, size: proxy.size) }, key = self.key(proxy.size)
            let run = Run(request: request, size: proxy.size, isPlain: isPlain)
            ZStack {
                backdrop
                if isPlain {
                    if let request, !dynamicTypeSize.hidesDecoration { ParkLapLine(camera: request.camera, lap: request.park.lap) }
                } else {
                    if let image = still ?? ParkStills.shared.known(key)?.image {
                        Image(decorative: image, scale: displayScale).resizable().transition(.opacity)
                    } else if motion != nil, let image = ParkStills.shared.anyKnown(sessionId: sessionId) {
                        // The same place from the same side: the picture of its card, out of focus.
                        Image(decorative: image, scale: displayScale).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .blur(radius: 24, opaque: true)
                            .overlay(.black.opacity(0.25))
                            .clipped()
                    }
                    if let stage {
                        ParkMetalView(stage: stage, motion: motion, scale: displayScale, reduceMotion: reduceMotion)
                            .transition(.opacity)
                    }
                }
            }
            .task(id: run) {
                guard motion == nil, !isPlain, proxy.size.width > 0, proxy.size.height > 0 else { return }
                await loadStill(request, key: key, size: proxy.size)
            }
            // Not a `.task`: SwiftUI cancels those while a screen is pushed, and does not always start them again.
            .onChange(of: run, initial: true) {
                loading?.cancel()
                guard motion != nil, !isPlain, let request, stage?.request != request else { return }
                loading = Task { await loadStage(request, key: key) }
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
        guard let sky else { return .black }
        let color = ParkLight(sky).backdrop
        return Color(.sRGBLinear, red: color.x, green: color.y, blue: color.z)
    }

    private func key(_ size: CGSize) -> ParkStills.Key {
        ParkStills.Key(sessionId: sessionId, width: Int(size.width * displayScale), height: Int(size.height * displayScale))
    }

    private func makeRequest(_ park: ParkScene, size: CGSize) -> ParkRequest? {
        guard let sky else { return nil }
        return ParkRequest(
            park: park, sky: sky, size: SIMD2(size.width.rounded(), size.height.rounded()),
            zones: ParkTextZones(
                headerBottom: headerBottom.rounded(), footerTop: (headerBottom + parkHeight).rounded(),
                leading: insets.leading.rounded(), trailing: insets.trailing.rounded()
            ),
            hasPark: !dynamicTypeSize.hidesDecoration
        )
    }

    private func loadStage(_ request: ParkRequest, key: ParkStills.Key) async {
        // What this screen looked like last time, while its park loads.
        if still == nil, let stored = await ParkStills.shared.stored(key), !Task.isCancelled { still = stored.image }
        guard let ground = await ParkPhotos.shared.ground(for: request.park) else { return }
        let camera = await request.preparedCamera()
        guard !Task.isCancelled else { return }
        withRpplAnimation(stage == nil ? .easeOut(duration: 0.3) : nil) {
            stage = ParkStage(request: request, camera: camera, ground: ground)
        }
        // For the next time this screen opens, once it has come to rest.
        guard keepsStill else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled else { return }
        _ = await ParkStills.shared.still(request, key: key)
    }

    private func loadStill(_ request: ParkRequest?, key: ParkStills.Key, size: CGSize) async {
        // The picture of last time first, at once: the card should look as if it was always there.
        let stored = await ParkStills.shared.stored(key)
        guard !Task.isCancelled else { return }
        if still == nil, let stored { still = stored.image }
        var fingerprint: String?
        if let stamp {
            let text = "\(stamp()) \(size) \(headerBottom) \(parkHeight) \(insets) \(dynamicTypeSize.hidesDecoration)"
            fingerprint = await ParkStills.fingerprint(text)
            // Still right: nothing to work out or draw.
            if stored?.fingerprint == fingerprint { return }
        }
        guard let request else {
            needsPark?()
            return
        }
        guard let image = await ParkStills.shared.still(request, key: key, fingerprint: fingerprint), !Task.isCancelled,
              image !== still else { return }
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

    /// The zones while the text slides away (`immersed` 1): the lens blurs only the top and the bottom edge of the screen.
    func zones(immersed: Double) -> ParkTextZones {
        guard immersed > 0 else { return zones }
        func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * immersed }
        return ParkTextZones(
            headerBottom: mix(zones.headerBottom, size.y * 0.16), footerTop: mix(zones.footerTop, size.y * 0.88),
            leading: zones.leading, trailing: zones.trailing
        )
    }

    /// The moment a still shows, another one for every session.
    var stillTime: Double { 40 + Double(sky.seed % 97) }

    /// `ground` is how many pixels a point the ground gets.
    /// Below `tilesTop` tiles cover the park; `dim` is 0...1.
    func moment(
        camera: ParkCamera, time: Double, scale: Double, ground: Double = groundScale,
        tilesTop: Double = .infinity, dim: Double = 0, zones: ParkTextZones? = nil
    ) -> ParkRenderer.Moment {
        let zones = zones ?? self.zones
        return ParkRenderer.Moment(
            uniforms: ParkUniforms.values(
                camera: camera, sky: sky, zones: zones, pixelsPerPoint: ground, time: time,
                photoMeters: ParkPhotos.sideMeters, wideMeters: ParkPhotos.wideMeters, screenScale: scale,
                tilesTop: tilesTop, dim: dim
            ),
            corners: hasPark
                ? ParkDrawing(
                    scene: park, sky: sky, camera: camera, zones: zones, time: time, tilesTop: tilesTop
                ).corners : []
        )
    }

    @concurrent func image(on ground: ParkGround, scale: Double) async -> CGImage? {
        await ParkRenderer.shared?.image(
            ground, moment: moment(camera: camera, time: stillTime, scale: scale), points: size,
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

/// A scrolling screen in front of its session's park. The park stays put and goes out of focus behind the tiles that
/// scroll over it (not with Reduce Motion); the first `headerHeight` points of the content are the text above it. Content
/// gives the open part `parkTurnArea()`, so a finger turns the park.
struct ParkSceneScaffold<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var rest: Rest?
    @State private var isScrolled = false
    @AppStorage(AppSettingsKey.debugParkFullscreen) private var opensFullscreen = false
    @AppStorage(AppSettingsKey.debugParkFullscreenParallax) private var parallax = 0.3
    let sessionId: String
    /// Nil while loading: the park of last time shows, if there is one.
    let sky: SkyScene?
    let park: ParkScene?
    let headerHeight: CGFloat
    let parkHeight: CGFloat
    /// Shows at the top once the big title scrolled away. Not in the navigation bar, which jumps when it gets a title.
    let title: String?
    /// The park slowly sweeps from side to side by itself, for a screen about the park rather than one of its sessions.
    var flies = false
    /// Owned by the screen, which hides its own buttons while the park is in front.
    let motion: ParkMotion
    @ViewBuilder let content: Content

    /// The screen before anything scrolled.
    private struct Rest: Equatable {
        let size: CGSize
        let insets: EdgeInsets
    }

    var body: some View {
        GeometryReader { proxy in
            let now = Rest(size: proxy.size, insets: proxy.safeAreaInsets)
            let rest = rest ?? now
            let isOnPark = sky != nil || ParkStills.shared.anyKnown(sessionId: sessionId) != nil
            ZStack(alignment: .top) {
                if isOnPark {
                    ParkSceneView(
                        sessionId: sessionId,
                        // Its place in the picture depends on the text above it.
                        park: headerHeight > 0 ? park : nil,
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
                    .environment(\.colorScheme, isOnPark ? .dark : colorScheme)
                    .scrollDisabled(motion.isImmersed)
                    .toolbar {
                        // The system's own back button is the way back to the screen with text, with the reset next to it.
                        if motion.isImmersed {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Back", systemImage: "chevron.left") {
                                    withRpplAnimation(.easeInOut(duration: 0.6)) { motion.isImmersed = false }
                                }
                                .labelStyle(.iconOnly)
                            }
                            if motion.isChanged {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("Reset view", systemImage: "arrow.counterclockwise") { motion.reset = true }
                                        .labelStyle(.iconOnly)
                                }
                            }
                        }
                    }
                    .modifier(ParkSceneBar(isOnPark: isOnPark, isImmersed: motion.isImmersed))
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                        motion.scrolled = offset + rest.insets.top
                        if isScrolled != (motion.scrolled > 6) { isScrolled.toggle() }
                    }
                if isOnPark, !motion.isImmersed {
                    ParkSceneTop(title: title, isScrolled: isScrolled, insets: rest.insets).ignoresSafeArea()
                }
                if motion.isImmersed {
                    ParkTouchArea(motion: motion).ignoresSafeArea()
                }
            }
            .onChange(of: flies, initial: true) { motion.flies = flies }
            .onChange(of: opensFullscreen && isOnPark && park != nil && sky != nil, initial: true) { _, opens in
                motion.opens = opens ? { withRpplAnimation(.easeInOut(duration: 0.6)) { motion.isImmersed = true } } : nil
                if !opens { motion.isImmersed = false }
            }
            .onChange(of: parallax, initial: true) { motion.parallax = parallax }
            .onChange(of: now, initial: true) {
                // The bars that leave with the text would move the park.
                if !motion.isImmersed, !isScrolled || self.rest?.size != now.size { self.rest = now }
            }
        }
    }
}

/// What scrolls away under the clock and the buttons fades out, and the title stands there in small.
private struct ParkSceneTop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let title: String?
    let isScrolled: Bool
    let insets: EdgeInsets

    var body: some View {
        // Clock and buttons are above the content, or on iPhone Duo beside it.
        let hasBar = insets.top > 60, middle = max(28, insets.top - 22)
        ZStack(alignment: .top) {
            Rectangle()
                .fill(reduceTransparency ? AnyShapeStyle(Color.black.opacity(0.8)) : AnyShapeStyle(.ultraThinMaterial))
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                .frame(height: middle + 52)
                .opacity(isScrolled ? 1 : 0)
            Text(title ?? "")
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: hasBar ? .center : .leading)
                .padding(.leading, insets.leading + (hasBar ? 72 : 20))
                .padding(.trailing, insets.trailing + (hasBar ? 130 : 20))
                .padding(.top, middle - (hasBar ? 32 : 22))
                .opacity(title == nil ? 0 : 1)
                .accessibilityHidden(title == nil)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
        .rpplAnimation(.easeOut(duration: 0.2), value: isScrolled)
        .rpplAnimation(.easeOut(duration: 0.2), value: title == nil)
    }
}

/// The navigation bar over a park scene: white clock and buttons, and no background or title of its own.
private struct ParkSceneBar: ViewModifier {
    /// False while there is no scene: the bar stays as it is.
    let isOnPark: Bool
    /// The park is in front: no bars at all.
    let isImmersed: Bool

    func body(content: Content) -> some View {
        content
            // Without a visible background the system ignores the colour scheme, and the clock stays black.
            .toolbarBackgroundVisibility(isOnPark ? .visible : .automatic, for: .navigationBar)
            .toolbarBackground(.clear, for: .navigationBar)
            .toolbarColorScheme(isOnPark ? .dark : nil, for: .navigationBar)
            // `ParkSceneTop` does this without the jumps.
            .scrollEdgeEffectHidden(isOnPark, for: .top)
            .toolbarVisibility(isImmersed ? .hidden : .automatic, for: .tabBar)
    }
}
