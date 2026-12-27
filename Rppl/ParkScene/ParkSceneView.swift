import CoreMotion
import RpplCore
import SwiftUI

// TEMP: removed before merge.
@MainActor enum ParkTrace {
    static var lines: [String] = []
    static let start = ContinuousClock.now
    static func add(_ text: String) {
        let time = Double((ContinuousClock.now - start) / .milliseconds(1))
        if lines.last?.hasSuffix(text) != true { lines.append("\(Int(time)) \(text)") }
    }
}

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
    @Environment(\.scenePhase) private var scenePhase
    /// Nil until the lap and the park are known: the plain colour shows.
    let park: ParkScene?
    let sky: SkyScene
    /// Bottom of the header text, from the top of this view.
    let headerBottom: CGFloat
    /// Height of the open part between the header and the content below it.
    let parkHeight: CGFloat
    /// Room at the sides that buttons and clock take.
    var insets = EdgeInsets()
    /// Weather that moves for a moment, and a view that follows the tilt of the phone.
    var isLive = false

    @State private var frame: ParkFrame?
    /// Seconds of weather shown; it stays used up when the view scrolls back in.
    @State private var played = 0.0

    var body: some View {
        GeometryReader { proxy in
            let request = park.map {
                ParkFrameRequest(
                    park: $0, sky: sky, size: SIMD2(proxy.size.width.rounded(), proxy.size.height.rounded()),
                    zones: ParkTextZones(
                        headerBottom: headerBottom.rounded(), footerTop: (headerBottom + parkHeight).rounded(),
                        leading: insets.leading.rounded(), trailing: insets.trailing.rounded()
                    )
                )
            }
            let shown = frame ?? request.flatMap(ParkFrames.shared.cached)
            let _ = isLive ? ParkTrace.add("body park \(park != nil) size \(proxy.size) header \(headerBottom) frame \(frame != nil) shown \(shown != nil) image \(shown?.image != nil) plain \(isPlain) moves \(moves)") : ()
            ZStack {
                backdrop
                if isPlain {
                    if let request, !dynamicTypeSize.hidesDecoration {
                        Canvas { context, _ in ParkFrame(request: request).overlay.drawLap(in: context) }
                    }
                } else if let shown {
                    Canvas(opaque: shown.image != nil) { context, size in
                        if let image = shown.image {
                            context.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: size))
                        }
                        if !dynamicTypeSize.hidesDecoration { shown.overlay.draw(in: context, hasGround: shown.image != nil) }
                    }
                    // A screen that is still sliding in keeps a fade that starts then at zero, so the park never showed
                    // once it was ready that fast: every session after the first.
                    .transition(isLive ? .identity : .opacity)
                }
            }
            .task(id: Run(request: isPlain ? nil : request, moves: moves)) {
                if isLive { ParkTrace.add("task request \(request != nil)") }
                guard !isPlain, let request, request.size.x > 0, request.size.y > 0 else { return }
                await run(request)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Run: Equatable {
        let request: ParkFrameRequest?
        let moves: Bool
    }

    /// One dark colour with only the lap, for whoever asked for less behind text.
    private var isPlain: Bool { reduceTransparency || contrast == .increased }

    private var moves: Bool {
        isLive && !reduceMotion && scenePhase == .active && !dynamicTypeSize.hidesDecoration
    }

    private var backdrop: Color {
        let color = ParkLight(sky).backdrop
        return Color(.sRGBLinear, red: color.x, green: color.y, blue: color.z)
    }

    private func run(_ request: ParkFrameRequest) async {
        if frame?.request != request {
            let still = await ParkFrames.shared.still(request)
            if isLive { ParkTrace.add("still image \(still.image != nil) cancelled \(Task.isCancelled)") }
            guard !Task.isCancelled else { return }
            if isLive { frame = still } else { withRpplAnimation(.easeOut(duration: 0.4)) { frame = still } }
        }
        guard moves, !ProcessInfo.processInfo.isLowPowerModeEnabled, var current = frame, current.image != nil,
              let ground = await ParkPhotos.shared.ground(for: request.park) else { return }
        let motion = TiltMeter()
        defer { motion.stop() }
        var last = ContinuousClock.now
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            let now = ContinuousClock.now
            let step = min(0.1, (now - last) / .seconds(1))
            last = now
            // Eight seconds of weather, then it comes to rest. After that only a tilt costs a new picture.
            let pace = min(1, max(0, (10.5 - played) / 2.5))
            let tilt = motion.read()
            guard pace > 0 || abs(tilt.x - current.tilt.x) + abs(tilt.y - current.tilt.y) > 0.03 else { continue }
            played += step
            current = await ParkFrames.draw(request, on: ground, tilt: tilt, time: current.time + step * pace)
            guard !Task.isCancelled, current.image != nil else { return }
            frame = current
        }
    }
}

struct ParkFrameRequest: Hashable {
    let park: ParkScene
    let sky: SkyScene
    let size: SIMD2<Double>
    let zones: ParkTextZones
}

/// One moment of a park: the ground as an image and all it takes to draw the rest over it.
struct ParkFrame {
    let request: ParkFrameRequest
    let camera: ParkCamera
    let tilt: SIMD2<Double>
    let time: Double
    /// Nil without a GPU; lap and towers then stand on the plain colour.
    var image: CGImage?

    /// Without a time: the moment a still shows, another one for every session.
    init(request: ParkFrameRequest, tilt: SIMD2<Double> = SIMD2(), time: Double? = nil) {
        self.request = request
        self.tilt = tilt
        self.time = time ?? 40 + Double(request.sky.seed % 97)
        camera = ParkCamera(scene: request.park, sky: request.sky, size: request.size, zones: request.zones).tilted(by: tilt)
    }

    var overlay: ParkOverlay {
        ParkOverlay(scene: request.park, sky: request.sky, camera: camera, zones: request.zones, time: time, tilt: tilt)
    }
}

/// Stills made so far, so a card that scrolls back does not draw its park again.
final class ParkFrames {
    static let shared = ParkFrames()

    private final class Entry {
        let frame: ParkFrame
        init(_ frame: ParkFrame) { self.frame = frame }
    }

    private static let pixelsPerPoint = 2.0
    private let cache = NSCache<NSNumber, Entry>()

    private init() {
        cache.totalCostLimit = 48 * 1_024 * 1_024
    }

    func cached(_ request: ParkFrameRequest) -> ParkFrame? {
        cache.object(forKey: request.hashValue as NSNumber)?.frame
    }

    func still(_ request: ParkFrameRequest) async -> ParkFrame {
        if let cached = cached(request) { return cached }
        guard let ground = await ParkPhotos.shared.ground(for: request.park) else { return ParkFrame(request: request) }
        let frame = await Self.draw(request, on: ground)
        if let image = frame.image {
            cache.setObject(Entry(frame), forKey: request.hashValue as NSNumber, cost: image.bytesPerRow * image.height)
        }
        return frame
    }

    static func draw(
        _ request: ParkFrameRequest, on ground: ParkGround, tilt: SIMD2<Double> = SIMD2(), time: Double? = nil
    ) async -> ParkFrame {
        var frame = ParkFrame(request: request, tilt: tilt, time: time)
        frame.image = await ParkRenderer.shared?.image(
            ground,
            uniforms: ParkUniforms.values(
                camera: frame.camera, sky: request.sky, zones: request.zones,
                pixelsPerPoint: pixelsPerPoint, time: frame.time, photoMeters: ParkPhotos.sideMeters,
                wideMeters: ParkPhotos.wideMeters
            ),
            width: Int(request.size.x * pixelsPerPoint),
            height: Int(request.size.y * pixelsPerPoint)
        )
        return frame
    }
}

/// How far the phone is tilted from the way it was held a moment ago, -1...1 both ways. Asks for no permission.
private final class TiltMeter {
    private let manager = CMMotionManager()
    private var rest: SIMD2<Double>?
    private var tilt = SIMD2<Double>()

    init() {
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates()
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    // ponytail: axes of an upright phone; in landscape a tilt moves the view the other way round.
    func read() -> SIMD2<Double> {
        guard let gravity = manager.deviceMotion?.gravity else { return tilt }
        let now = SIMD2(gravity.x, gravity.y), before = rest ?? now
        // The rest position follows slowly, so any way of holding the phone becomes the straight view.
        rest = before + (now - before) * 0.01
        let wanted = ((now - before) * 2.5).clamped(lowerBound: SIMD2(-1, -1), upperBound: SIMD2(1, 1))
        tilt += (wanted - tilt) * 0.2
        return tilt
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
/// (no blur with Reduce Motion); the first `headerHeight` points of the content are the text above it.
struct ParkSceneScaffold<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrolled: CGFloat = 0
    /// Nil while loading: the backdrop shows.
    let sky: SkyScene?
    let park: ParkScene?
    let headerHeight: CGFloat
    let parkHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let progress = min(1, max(0, scrolled / max(headerHeight + parkHeight, 1)))
            ZStack {
                if let sky, headerHeight > 0 {
                    ParkSceneView(
                        park: park,
                        sky: sky,
                        headerBottom: proxy.safeAreaInsets.top + headerHeight,
                        parkHeight: parkHeight,
                        insets: proxy.safeAreaInsets,
                        isLive: progress < 0.5
                    )
                    // Not further: the colours of the park have to shine through the tiles.
                    .blur(radius: reduceMotion ? 0 : 8 * progress, opaque: true)
                    // Section titles and tiles pass over the lightest part of the park.
                    .overlay(Color.black.opacity(0.35 * progress))
                    .ignoresSafeArea()
                }
                content
                    // White text and dark glass tiles, whatever the phone's own appearance.
                    .environment(\.colorScheme, sky == nil ? colorScheme : .dark)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        geometry.contentOffset.y + geometry.contentInsets.top
                    } action: { _, offset in
                        scrolled = offset
                    }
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
