import CoreMotion
import Metal
import RpplCore
import SwiftUI
import Synchronization

/// A park ready to be drawn.
struct ParkStage {
    let request: ParkRequest
    let camera: ParkCamera
    let ground: ParkGround
}

/// What moves the park of a screen. Read for every frame and never observed, so scrolling and turning do not make SwiftUI
/// build any view again.
@Observable
final class ParkMotion {
    /// Points the content scrolled.
    @ObservationIgnored var scrolled: CGFloat = 0
    /// Points a finger has moved to the side since it came down, nil without one.
    @ObservationIgnored var drag: CGFloat?
    /// Turns the park slowly from side to side without a finger.
    @ObservationIgnored var flies = false
}

/// The park of a whole screen, straight from the GPU to the display. Weather and water keep moving while the screen shows,
/// at 30 frames a second: a finger that turns or scrolls, or a phone that tilts (A15 GPU or newer), gets 60. A phone that
/// cannot keep up shows the park still, or without the tilt.
struct ParkMetalView: UIViewRepresentable {
    let stage: ParkStage
    let motion: ParkMotion?
    let scale: CGFloat
    let reduceMotion: Bool

    func makeUIView(context: Context) -> ParkDisplay { ParkDisplay() }

    func updateUIView(_ view: ParkDisplay, context: Context) {
        view.show(stage, motion: motion, scale: scale, reduceMotion: reduceMotion)
    }
}

/// Frames handed to the GPU that it has not finished. Counted off the main thread, where the GPU reports.
private nonisolated final class ParkFrames: Sendable {
    let waiting = Atomic<Int>(0)
}

final class ParkDisplay: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    private var stage: ParkStage?
    private var motion: ParkMotion?
    private var scale = 1.0
    private var reduceMotion = false
    private var link: CADisplayLink?
    /// The ground of the last frame, before the lens.
    private var sharp: MTLTexture?
    /// What the lens puts well out of focus of it.
    private var soft: MTLTexture?
    private var drawn: Drawn?
    /// Follows the tilt of the phone; only made while the park is in view and the GPU has room for 60 frames.
    private var tilt: TiltMeter?
    /// Degrees the phone is tilted.
    private var leaned = SIMD2<Double>()
    /// Pixels a point of `sharp`, and what the GPU can keep up with while the park moves.
    private var sharpScale = 0.0
    private var movingScale = ParkRequest.groundScale
    /// Frames the park has not moved.
    private var rested = 0
    /// Frames in a row that took the GPU too long with the fewest pixels.
    private var slow = 0
    /// The GPU of this phone cannot keep up: weather, water and flight stand still until the app starts again.
    private static var isTooMuch = false
    /// The ground cannot be drawn 60 times a second on this phone: the park does not follow the tilt until the app restarts.
    private static var cannotTilt = false
    /// Frames in a row that took longer than 60 frames a second allow.
    private var slowTilt = 0
    /// Frames a second asked of the screen, and the seconds a finger still gets all of them.
    private var rate: Float = 60
    private var hurry = 0.0
    private var lastScrolled: CGFloat = 0
    private var lastLeaned = SIMD2<Double>()
    private let frames = ParkFrames()

    private var time = 0.0
    /// Degrees a finger turned the park; springs back.
    private var turned = 0.0
    /// Seconds of flight; only counts while the park is in view and nobody holds it.
    private var flown = 0.0

    /// What the picture on screen was made from.
    private struct Drawn: Equatable {
        var turn: Double
        var lean = SIMD2<Double>()
        var time: Double
        var tilesTop: Double
        var dim: Double
    }

    /// The moment the ground shows.
    private var groundTime = -Double.infinity

    /// Furthest a finger turns the park, in degrees.
    private static let reach = 50.0
    /// Degrees the flight swings to each side, and seconds for a whole swing there and back.
    private static let sweep = 28.0, sweepSeconds = 50.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        guard let layer = layer as? CAMetalLayer else { return }
        layer.device = ParkRenderer.shared?.device
        layer.pixelFormat = ParkRenderer.pictureFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        // A frame of the wrong size, halfway a rotation, rather than none.
        layer.contentsGravity = .resize
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func show(_ stage: ParkStage, motion: ParkMotion?, scale: CGFloat, reduceMotion: Bool) {
        if self.stage?.request != stage.request {
            if self.stage == nil { time = stage.request.stillTime }
            drawn = nil
            groundTime = -.infinity
        }
        self.stage = stage
        self.motion = motion
        self.scale = scale
        self.reduceMotion = reduceMotion
        if window != nil { (layer as? CAMetalLayer)?.drawableSize = pixels }
    }

    /// The size of the picture on screen, in pixels.
    private var pixels: CGSize {
        guard let size = stage?.request.size else { return .zero }
        return CGSize(width: size.x * scale, height: size.y * scale)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        tilt = nil
        guard window != nil else {
            // Behind another screen or tab nothing is drawn: its pictures, some 50 MB on the GPU, go until it is back.
            // The last frame stays on the layer.
            sharp = nil
            soft = nil
            drawn = nil
            (layer as? CAMetalLayer)?.drawableSize = CGSize(width: 1, height: 1)
            return
        }
        (layer as? CAMetalLayer)?.drawableSize = pixels
        let link = CADisplayLink(target: self, selector: #selector(tick))
        rate = 60
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let stage else { return }
        let step = min(0.1, link.targetTimestamp - link.timestamp)
        let zones = stage.request.zones
        let scrolled = max(0, motion?.scrolled ?? 0), progress = min(1, scrolled / max(zones.footerTop, 1))
        let process = ProcessInfo.processInfo
        let isStill = reduceMotion || process.isLowPowerModeEnabled || !stage.request.hasPark || Self.isTooMuch
            || process.thermalState == .serious || process.thermalState == .critical
        if !isStill {
            time += step
            // Held still by a finger, the flight waits.
            if motion?.flies == true, motion?.drag == nil, progress < 0.5 { flown += step }
        }
        // The phone's tilt turns the park a little, where the GPU has room for 60 frames and the ground is in view.
        if isStill || progress >= 0.5 || !Self.canTilt {
            tilt = nil
            leaned *= exp(-step * 6)
            if abs(leaned.x) + abs(leaned.y) < 0.02 { leaned = SIMD2() }
        } else {
            let meter = tilt ?? TiltMeter(from: leaned, logs: UserDefaults.standard.bool(forKey: AppSettingsKey.debugParkTiltLog))
            tilt = meter
            leaned = meter.read(
                step: step, orientation: window?.windowScene?.effectiveGeometry.interfaceOrientation,
                windowSize: window?.bounds.size ?? .zero
            )
        }
        // The park gives way less and less, and swings back when it is let go.
        if let drag = motion?.drag {
            turned = -Self.reach * tanh(drag / 260)
        } else {
            turned = abs(turned) < 0.02 ? 0 : turned * exp(-step * 5)
        }
        let flight = motion?.flies == true ? Self.sweep * sin(2 * .pi * flown / Self.sweepSeconds) : 0
        // Weather, water and flight are slow: half the frames show them as well, a warm phone gets a third.
        if motion?.drag != nil || turned != 0 || scrolled != lastScrolled || leaned != lastLeaned { hurry = 0.5 } else { hurry -= step }
        lastScrolled = scrolled
        lastLeaned = leaned
        let wanted: Float = hurry > 0 ? 60 : process.thermalState == .nominal ? 30 : 20
        if wanted != rate {
            rate = wanted
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, wanted), maximum: wanted, preferred: wanted)
        }
        draw(stage, Drawn(
            turn: turned + flight, lean: leaned, time: time, tilesTop: reduceMotion ? .infinity : zones.footerTop - scrolled,
            dim: 0.15 * progress
        ))
    }

    /// Fewer pixels for the ground when a frame takes the GPU too long: on a moving park a stutter shows, those do not.
    /// When even the fewest are too many, the park stops moving by itself.
    private func adapt(_ seconds: Double) {
        guard seconds > 0.011 else {
            slow = 0
            slowTilt = 0
            return
        }
        if movingScale > 1 {
            movingScale = max(1, movingScale - 0.1)
            return
        }
        if seconds > 0.0125, !Self.cannotTilt {
            // With the fewest pixels a frame still takes too long for 60 a second: weather and water go on at 30, the tilt not.
            slowTilt += 1
            if slowTilt >= 30 {
                Self.cannotTilt = true
                WakeLog.warning(.ui, "park scene: no tilt, the GPU took \(Int(seconds * 1_000)) ms a frame")
            }
        }
        if seconds > 0.016, !Self.isTooMuch {
            slow += 1
            guard slow >= 30 else { return }
            Self.isTooMuch = true
            WakeLog.warning(.ui, "park scene: still, the GPU took \(Int(seconds * 1_000)) ms a frame")
        }
    }

    /// Phones with an A15 GPU or newer, that have not shown to be too slow, and a screen that can show 60 frames.
    private static let canTiltGPU = ParkRenderer.shared?.device.supportsFamily(.apple8) ?? false
    private static var canTilt: Bool { canTiltGPU && !cannotTilt && !isTooMuch }

    private func draw(_ stage: ParkStage, _ next: Drawn) {
        // What nobody sees is not drawn.
        let isTurning = drawn.map { abs($0.turn - next.turn) + abs($0.lean.x - next.lean.x) + abs($0.lean.y - next.lean.y) > 0.02 } ?? true, isCovered = next.tilesTop <= 0
        let movesGround = isTurning || (!isCovered && next.time - groundTime > 0.025)
        let sky = stage.request.sky
        let falls = (sky.rain > 0 || sky.snow > 0) && drawn?.time != next.time
        rested = movesGround ? 0 : rested + 1
        // Once it lies still it gets all its pixels.
        let settles = rested == 20 && sharpScale < ParkRequest.groundScale
        guard movesGround || settles || falls || drawn?.tilesTop != next.tilesTop || drawn?.dim != next.dim else { return }
        guard let layer = layer as? CAMetalLayer, layer.drawableSize.width > 0, let renderer = ParkRenderer.shared else { return }
        // A GPU that is behind, such as while another park loads, gets no more: with all its pictures in use the screen
        // would make the main thread wait for one, up to a second every frame.
        guard frames.waiting.load(ordering: .relaxed) < 2 else { return }
        let request = stage.request
        // The lap stays with ground that is not drawn again.
        var next = next
        if !movesGround, !settles, let drawn {
            next.turn = drawn.turn
            next.lean = drawn.lean
        }
        let ground = movesGround ? movingScale : settles ? ParkRequest.groundScale : sharpScale
        let width = Int(request.size.x * ground), height = Int(request.size.y * ground)
        if sharp?.width != width || sharp?.height != height { sharp = renderer.groundCanvas(width: width, height: height) }
        // The blur depends on the ground and on where the tiles start, not on rain or snow.
        var blurs = movesGround || settles || drawn?.tilesTop != next.tilesTop
        if soft?.width != Int(request.size.x) || soft?.height != Int(request.size.y) {
            soft = renderer.softCanvas(points: request.size)
            blurs = true
        }
        guard let sharp, let soft, let commands = renderer.makeCommands(), let drawable = layer.nextDrawable() else { return }
        let moment = request.moment(
            camera: stage.camera.turned(by: SIMD2(next.turn, 0) + next.lean), time: next.time, scale: scale,
            ground: ground, tilesTop: next.tilesTop, dim: next.dim
        )
        if movesGround || settles {
            renderer.drawGround(stage.ground, uniforms: moment.uniforms, to: sharp, in: commands)
            sharpScale = ground
            groundTime = next.time
        }
        if blurs { renderer.drawBlur(of: sharp, uniforms: moment.uniforms, to: soft, in: commands) }
        renderer.drawPicture(moment, ground: sharp, blur: soft, to: drawable.texture, in: commands)
        frames.waiting.add(1, ordering: .relaxed)
        commands.addCompletedHandler { [weak self, frames] done in
            frames.waiting.subtract(1, ordering: .relaxed)
            guard movesGround else { return }
            let seconds = done.gpuEndTime - done.gpuStartTime
            Task { @MainActor [weak self] in self?.adapt(seconds) }
        }
        commands.present(drawable)
        commands.commit()
        drawn = next
    }
}

extension View {
    /// Lets a finger that moves to the side turn the park of the surrounding `ParkSceneScaffold`. Up and down still scrolls.
    func parkTurnArea() -> some View { modifier(ParkTurnArea()) }
}

private struct ParkTurnArea: ViewModifier {
    @Environment(ParkMotion.self) private var motion: ParkMotion?

    func body(content: Content) -> some View {
        content
            .contentShape(.rect)
            .gesture(ParkTurnGesture(motion: motion))
    }
}

private struct ParkTurnGesture: UIGestureRecognizerRepresentable {
    let motion: ParkMotion?

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: motion?.drag = recognizer.translation(in: recognizer.view).x
        default: motion?.drag = nil
        }
    }
}

/// How far the phone is tilted from the way it was held a moment ago, as degrees to turn the view. Asks for no permission.
private final class TiltMeter {
    private let manager = CMMotionManager()
    private var rest: SIMD2<Double>?
    private var turn: SIMD2<Double>
    private var log: TiltLog?

    /// Starts from the view that is shown, so it glides back to the middle instead of jumping.
    init(from turn: SIMD2<Double>, logs: Bool) {
        self.turn = turn
        if logs { log = TiltLog() }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates()
    }

    isolated deinit { manager.stopDeviceMotionUpdates() }

    /// Whether the sensor lies upright (long axis up) although the window says landscape. Decided by the sensor with a margin,
    /// and kept in between, so a phone lying flat or tilted halfway does not flip.
    private var isUpright: Bool?

    private func usesPortraitAxes(_ gravity: CMAcceleration, _ orientation: UIInterfaceOrientation?) -> Bool {
        guard orientation == .landscapeLeft || orientation == .landscapeRight else {
            isUpright = nil
            return false
        }
        let lead = abs(gravity.y) - abs(gravity.x)
        let before = isUpright
        if lead > 0.3 { isUpright = true } else if lead < -0.3 { isUpright = false }
        // A change of the axes would put the slow rest position on the wrong axis.
        if before != nil, before != isUpright { rest = nil }
        return isUpright ?? false
    }

    func read(step: Double, orientation: UIInterfaceOrientation?, windowSize: CGSize) -> SIMD2<Double> {
        var wanted = SIMD2<Double>()
        if let motion = manager.deviceMotion {
            let gravity = motion.gravity
            // Right and up of the screen, whichever way it is held. The unfolded iPhone Duo says landscape while its sensor axes
            // still lie as upright (measured 2026-12-30), so a landscape window held upright counts as portrait.
            let orientation = usesPortraitAxes(gravity, orientation) ? UIInterfaceOrientation.portrait : orientation
            let now = switch orientation {
            case .landscapeLeft: SIMD2(gravity.y, -gravity.x)
            case .landscapeRight: SIMD2(-gravity.y, gravity.x)
            case .portraitUpsideDown: SIMD2(-gravity.x, -gravity.y)
            default: SIMD2(gravity.x, gravity.y)
            }
            let before = rest ?? now
            // The rest position follows slowly, so any way of holding the phone becomes the straight view.
            rest = before + (now - before) * (1 - exp(-step * 0.3))
            wanted = ((now - before) * SIMD2(50, 28)).clamped(lowerBound: SIMD2(-14, -7), upperBound: SIMD2(14, 7))
            log?.add(motion: motion, now: now, rest: rest ?? now, orientation: orientation, windowSize: windowSize, step: step)
        }
        turn += (wanted - turn) * (1 - exp(-step * 9))
        log?.add(turn: turn)
        return turn
    }
}

/// Debug toggle "Log park tilt": one line a second in the debug log with the extremes of what the motion sensor and the tilt
/// did in that second, to find out why a phone turns the park too much. Not on by default.
private struct TiltLog {
    private var seconds = 0.0
    private var frames = 0
    private var gravityLow = SIMD3<Double>(repeating: 9), gravityHigh = SIMD3<Double>(repeating: -9)
    private var nowLow = SIMD2<Double>(repeating: 9), nowHigh = SIMD2<Double>(repeating: -9)
    private var turnLow = SIMD2<Double>(repeating: 99), turnHigh = SIMD2<Double>(repeating: -99)
    private var accelerated = 0.0, rotated = 0.0
    private var restNow = SIMD2<Double>()
    private var text = ""

    mutating func add(
        motion: CMDeviceMotion, now: SIMD2<Double>, rest: SIMD2<Double>, orientation: UIInterfaceOrientation?,
        windowSize: CGSize, step: Double
    ) {
        let g = SIMD3(motion.gravity.x, motion.gravity.y, motion.gravity.z)
        gravityLow = pointwiseMin(gravityLow, g)
        gravityHigh = pointwiseMax(gravityHigh, g)
        nowLow = pointwiseMin(nowLow, now)
        nowHigh = pointwiseMax(nowHigh, now)
        let a = motion.userAcceleration, w = motion.rotationRate
        accelerated = max(accelerated, (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot())
        rotated = max(rotated, (w.x * w.x + w.y * w.y + w.z * w.z).squareRoot())
        restNow = rest
        frames += 1
        seconds += step
        text = "orientation=\(orientation?.rawValue ?? -1) window=\(Int(windowSize.width))x\(Int(windowSize.height))"
            + " idiom=\(UIDevice.current.userInterfaceIdiom.rawValue)"
    }

    mutating func add(turn: SIMD2<Double>) {
        turnLow = pointwiseMin(turnLow, turn)
        turnHigh = pointwiseMax(turnHigh, turn)
        guard seconds >= 1 else { return }
        func f(_ v: Double) -> String { String(format: "%.2f", v) }
        let gravity = "gravityX=\(f(gravityLow.x))…\(f(gravityHigh.x)) gravityY=\(f(gravityLow.y))…\(f(gravityHigh.y)) gravityZ=\(f(gravityLow.z))…\(f(gravityHigh.z))"
        let screen = "rightOfScreen=\(f(nowLow.x))…\(f(nowHigh.x)) upOfScreen=\(f(nowLow.y))…\(f(nowHigh.y)) rest=\(f(restNow.x)),\(f(restNow.y))"
        let turned = "turnDeg=\(f(turnLow.x))…\(f(turnHigh.x)),\(f(turnLow.y))…\(f(turnHigh.y))"
        let moved = "accelG=\(f(accelerated)) rotationRad/s=\(f(rotated))"
        WakeLog.warning(.ui, "park tilt \(text) frames=\(frames) \(gravity) \(screen) \(turned) \(moved)")
        self = TiltLog()
    }
}
