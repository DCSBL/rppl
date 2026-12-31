import CoreMotion
import Metal
import RpplCore
import SwiftUI
import Synchronization
import simd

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
    /// What a tap on the open part of the screen does, nil when it does nothing.
    @ObservationIgnored var opens: (() -> Void)?
    /// The text and tiles slid away and the park is in front. Observed: the screen moves its content for it.
    var isImmersed = false
    /// How much of the phone's tilt the park follows in front, 0...1.
    @ObservationIgnored var parallax = 0.3
    /// What a pinch may zoom to. A little beyond it gives way like the end of a list, then springs back.
    static let zoomRange = 0.5...1.6
    /// What fingers did in front since the last frame: points moved by one finger, degrees tilted, degrees turned.
    @ObservationIgnored var slide = SIMD2<Double>()
    @ObservationIgnored var tiltBy = 0.0
    @ObservationIgnored var turnBy = 0.0
    /// A finger is on the park in front.
    @ObservationIgnored var touching = false
    /// How close the park is seen: a pinch sets it, 1 is the view it opened with.
    @ObservationIgnored var zoom = 1.0
    /// A button asked for the opening view again: turned back by the shortest way, and zoomed back.
    @ObservationIgnored var reset = false
    /// The park is turned or zoomed away from the opening view. Observed, so a button can show.
    var isChanged = false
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
    /// Degrees a finger turned the park.
    private var turned = 0.0
    /// Degrees a second the park still turns after a finger let go.
    private var spin = 0.0
    /// The zoom that shows, which follows `ParkMotion.zoom`.
    private var zoomed = 1.0
    private var isResetting = false
    /// How much closer the park in front comes: a little, but never so close that it leaves the picture.
    private var lift = 1.2
    /// 0 on the screen with text, 1 with the park in front; follows `ParkMotion.isImmersed`.
    private var immersion = 0.0
    /// Degrees the finger leaned the view over, and metres it moved over the ground.
    private var leaning = 0.0
    private var shifted = SIMD2<Double>()
    private var lastDrag: CGFloat?
    /// Seconds of flight; only counts while the park is in view and nobody holds it.
    private var flown = 0.0

    /// What the picture on screen was made from.
    private struct Drawn: Equatable {
        var turn: Double
        var lean = SIMD2<Double>()
        var zoom = 1.0
        var leaning = 0.0
        var shifted = SIMD2<Double>()
        var immersion = 0.0
        var time: Double
        var tilesTop: Double
        var dim: Double
    }

    /// The moment the ground shows.
    private var groundTime = -Double.infinity

    /// Furthest a finger lets the park stay turned on a screen with text, in degrees.
    private static let reach = 50.0
    /// Degrees the park turns for a point of finger; it turns all the way round.
    private static let degreesPerPoint = 0.35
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
        if self.stage?.request != stage.request {
            lift = min(1.2, max(0.5, stage.camera.zoomToFit(stage.request.park.landmarks)))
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
            // Held still by a finger, the flight waits, and so it does once the view up front was changed by hand: the reset
            // button brings the slow flight back.
            let isHandMade = motion?.isImmersed == true && motion?.isChanged == true
            if motion?.flies == true, motion?.drag == nil, motion?.touching != true, !isHandMade, progress < 0.5 { flown += step }
        }
        // The phone's tilt turns the park a little, where the GPU has room for 60 frames and the ground is in view.
        if isStill || progress >= 0.5 || !Self.canTilt {
            tilt = nil
            leaned *= exp(-step * 6)
            if abs(leaned.x) + abs(leaned.y) < 0.02 { leaned = SIMD2() }
        } else {
            let meter = tilt ?? TiltMeter(from: leaned)
            tilt = meter
            leaned = meter.read(
                step: step, orientation: window?.windowScene?.effectiveGeometry.interfaceOrientation,
                windowSize: window?.bounds.size ?? .zero
            )
        }
        // In front the park follows the phone far less.
        if immersion > 0 { leaned *= 1 - immersion * (1 - (motion?.parallax ?? 0.3)) }
        let immersed = motion?.isImmersed == true
        let target = immersed ? 1.0 : 0.0
        immersion = abs(immersion - target) < 0.002 ? target : immersion + (target - immersion) * (1 - exp(-step * 5))
        if immersed, motion?.touching == true { isResetting = false }
        if immersed {
            let touch = motion?.slide ?? SIMD2()
            let tilted = motion?.tiltBy ?? 0, rotated = motion?.turnBy ?? 0
            motion?.slide = SIMD2()
            motion?.tiltBy = 0
            motion?.turnBy = 0
            if isResetting {
                spin = 0
                let round = (turned + 540).truncatingRemainder(dividingBy: 360) - 180
                turned = abs(round) < 0.05 ? 0 : round * exp(-step * 6)
                leaning = abs(leaning) < 0.05 ? 0 : leaning * exp(-step * 6)
                shifted = simd_length(shifted) < 0.5 ? SIMD2() : shifted * exp(-step * 6)
                if turned == 0, leaning == 0, shifted == SIMD2(), abs(zoomed - 1) < 0.002 { isResetting = false }
            } else {
                turned = (turned - rotated).truncatingRemainder(dividingBy: 360)
                let lean = Self.leanRange(stage)
                leaning = min(lean.upperBound + 25, max(lean.lowerBound - 25, leaning - tilted))
                if touch != SIMD2() { shifted = Self.moved(shifted, by: touch, camera: viewed(stage)) }
                // Let go past an end of the tilt or of moving over the ground: back it goes.
                if motion?.touching != true {
                    let inside = min(lean.upperBound, max(lean.lowerBound, leaning))
                    leaning = abs(leaning - inside) < 0.02 ? inside : leaning + (inside - leaning) * (1 - exp(-step * 8))
                    let length = simd_length(shifted)
                    if length > Self.panLimit {
                        let back = shifted * (Self.panLimit / length)
                        shifted = length - Self.panLimit < 0.5 ? back : shifted + (back - shifted) * (1 - exp(-step * 8))
                    }
                }
            }
        } else if immersion > 0.001 {
            // On its way back to the screen with text: the view of the session again.
            spin = 0
            let round = (turned + 540).truncatingRemainder(dividingBy: 360) - 180
            turned = abs(round) < 0.05 ? 0 : round * exp(-step * 6)
            leaning = abs(leaning) < 0.05 ? 0 : leaning * exp(-step * 6)
            shifted = simd_length(shifted) < 0.5 ? SIMD2() : shifted * exp(-step * 6)
            motion?.zoom = 1
        } else if let drag = motion?.drag {
            let moved = Double(drag - (lastDrag ?? drag)) * Self.degreesPerPoint
            lastDrag = drag
            turned = (turned - moved).truncatingRemainder(dividingBy: 360)
            spin = -moved / max(step, 1.0 / 240)
        } else {
            lastDrag = nil
            spin = 0
            // By the shortest way round: a turn that ended within the reach stays where it is.
            let round = (turned + 540).truncatingRemainder(dividingBy: 360) - 180
            let goal = min(Self.reach, max(-Self.reach, round))
            if abs(round - goal) < 0.02 { turned = round } else { turned = round + (goal - round) * (1 - exp(-step * 5)) }
        }
        if motion?.reset == true {
            motion?.reset = false
            isResetting = true
            motion?.zoom = 1
        }
        // Closer than the open view is for walking around in; the park in front is a little closer than on the screen.
        var pinched = motion?.zoom ?? 1
        let range = ParkMotion.zoomRange
        if motion?.touching != true, !range.contains(pinched) {
            // Let go beyond the end: back it goes.
            let inside = min(range.upperBound, max(range.lowerBound, pinched))
            pinched = abs(pinched - inside) < 0.002 ? inside : pinched + (inside - pinched) * (1 - exp(-step * 9))
            motion?.zoom = pinched
        }
        let goalZoom = Self.rubber(pinched, range, give: 0.35)
        zoomed = abs(zoomed - goalZoom) < 0.0005 ? goalZoom : zoomed + (goalZoom - zoomed) * (1 - exp(-step * 10))
        let shownLeaning = Self.rubber(leaning, Self.leanRange(stage), give: 10)
        let shownShift = Self.rubbered(shifted)
        let isChanged = abs(turned) > 1 || abs(goalZoom - 1) > 0.02 || abs(shownLeaning) > 1 || simd_length(shownShift) > 2
        if let motion, motion.isChanged != isChanged { motion.isChanged = isChanged }
        let flight = motion?.flies == true ? Self.sweep * sin(2 * .pi * flown / Self.sweepSeconds) : 0
        // Weather, water and flight are slow: half the frames show them as well, a warm phone gets a third.
        if motion?.drag != nil || motion?.touching == true || spin != 0 || abs(turned) > Self.reach || isResetting || zoomed != goalZoom
            || immersion != target || (immersion > 0 && leaned != lastLeaned) || scrolled != lastScrolled || leaned != lastLeaned { hurry = 0.5 } else { hurry -= step }
        lastScrolled = scrolled
        lastLeaned = leaned
        let wanted: Float = hurry > 0 ? 60 : process.thermalState == .nominal ? 30 : 20
        if wanted != rate {
            rate = wanted
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, wanted), maximum: wanted, preferred: wanted)
        }
        let shown = stage.request.zones(immersed: immersion)
        draw(stage, Drawn(
            turn: turned + flight, lean: leaned, zoom: zoomed * (1 + (lift - 1) * immersion), leaning: shownLeaning, shifted: shownShift,
            immersion: immersion, time: time,
            tilesTop: reduceMotion ? .infinity : shown.footerTop - scrolled * (1 - immersion), dim: 0.15 * progress * (1 - immersion)
        ))
    }

    /// The zoom that shows: a pinch beyond the ends gives way less and less.
    private static func rubber(_ value: Double, _ range: ClosedRange<Double>, give: Double) -> Double {
        if value > range.upperBound { return range.upperBound + give * tanh((value - range.upperBound) / give) }
        if value < range.lowerBound { return range.lowerBound - give * tanh((range.lowerBound - value) / give) }
        return value
    }

    /// Where it moved over the ground gives way past `panLimit` metres.
    private static func rubbered(_ shift: SIMD2<Double>) -> SIMD2<Double> {
        let length = simd_length(shift)
        guard length > panLimit else { return shift }
        return shift / length * (panLimit + 90 * tanh((length - panLimit) / 90))
    }

    /// Degrees the view may lean from the session's own: from looking straight down to just below a horizon.
    private static func leanRange(_ stage: ParkStage) -> ClosedRange<Double> {
        -stage.camera.pitch...max(0, 63 - stage.camera.pitch)
    }

    /// Furthest the park moves over the ground from where it was first seen, in metres.
    private static let panLimit = 350.0

    /// The view as it is drawn now.
    private func viewed(_ stage: ParkStage) -> ParkCamera {
        stage.camera.turned(
            by: SIMD2(turned, Self.rubber(leaning, Self.leanRange(stage), give: 10)) + leaned,
            zoom: zoomed * (1 + (lift - 1) * immersion), shift: Self.rubbered(shifted), recenter: immersion
        )
    }

    /// The ground follows a finger that moves `points` over the screen, within `panLimit` metres of where the park was first seen.
    private static func moved(_ shift: SIMD2<Double>, by points: SIMD2<Double>, camera: ParkCamera) -> SIMD2<Double> {
        let metres = camera.metersPerPoint, turn = camera.heading * .pi / 180
        let right = SIMD2(cos(turn), -sin(turn)), ahead = SIMD2(sin(turn), cos(turn))
        let slant = max(0.35, cos(camera.pitch * .pi / 180))
        var next = shift - right * (points.x * metres) + ahead * (points.y * metres / slant)
        let length = simd_length(next)
        if length > panLimit + 400 { next *= (panLimit + 400) / length }
        return next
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
        let isTurning = drawn.map { abs($0.turn - next.turn) + 50 * abs($0.zoom - next.zoom) + 50 * abs($0.immersion - next.immersion) + abs($0.leaning - next.leaning) + simd_length($0.shifted - next.shifted) + abs($0.lean.x - next.lean.x) + abs($0.lean.y - next.lean.y) > 0.02 } ?? true, isCovered = next.tilesTop <= 0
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
            next.zoom = drawn.zoom
            next.leaning = drawn.leaning
            next.shifted = drawn.shifted
            next.immersion = drawn.immersion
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
            camera: stage.camera.turned(
                by: SIMD2(next.turn, next.leaning) + next.lean, zoom: next.zoom, shift: next.shifted, recenter: next.immersion
            ),
            time: next.time, scale: scale, ground: ground, tilesTop: next.tilesTop, dim: next.dim,
            zones: request.zones(immersed: next.immersion)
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
            .onTapGesture { motion?.opens?() }
            .gesture(ParkTurnGesture(motion: motion))
            .accessibilityHidden(motion?.opens == nil)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(String(localized: "Show park full screen"))
            .accessibilityAction { motion?.opens?() }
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

/// The fingers on the park in front, as in Apple Maps: one finger moves the park over the ground, two fingers side by side
/// lean it over, two fingers twisting turn it, and a pinch zooms.
struct ParkTouchArea: UIViewRepresentable {
    let motion: ParkMotion

    func makeUIView(context: Context) -> ParkTouchView { ParkTouchView(motion: motion) }
    func updateUIView(_ view: ParkTouchView, context: Context) { view.motion = motion }
}

final class ParkTouchView: UIView, UIGestureRecognizerDelegate {
    var motion: ParkMotion
    private let one = UIPanGestureRecognizer()
    private let two = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let twist = UIRotationGestureRecognizer()

    init(motion: ParkMotion) {
        self.motion = motion
        super.init(frame: .zero)
        one.maximumNumberOfTouches = 1
        two.minimumNumberOfTouches = 2
        two.maximumNumberOfTouches = 2
        one.addTarget(self, action: #selector(moveOne))
        two.addTarget(self, action: #selector(moveTwo))
        pinch.addTarget(self, action: #selector(zoomed))
        twist.addTarget(self, action: #selector(twisted))
        for recognizer in [one, two, pinch, twist] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func gestureRecognizer(_ first: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith second: UIGestureRecognizer) -> Bool {
        first !== one && second !== one
    }

    private func touchesChanged() {
        motion.touching = [one, two, pinch, twist].contains { $0.state == .began || $0.state == .changed }
    }

    @objc private func moveOne(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        motion.slide += SIMD2(Double(moved.x), Double(moved.y))
        touchesChanged()
    }

    @objc private func moveTwo(_ pan: UIPanGestureRecognizer) {
        let moved = pan.translation(in: self)
        pan.setTranslation(.zero, in: self)
        motion.tiltBy += Double(moved.y) * 0.25
        touchesChanged()
    }

    @objc private func zoomed(_ pinch: UIPinchGestureRecognizer) {
        let range = ParkMotion.zoomRange
        motion.zoom = min(range.upperBound + 1.2, max(range.lowerBound - 0.4, motion.zoom * Double(pinch.scale)))
        pinch.scale = 1
        touchesChanged()
    }

    @objc private func twisted(_ twist: UIRotationGestureRecognizer) {
        motion.turnBy += Double(twist.rotation) * 180 / .pi
        twist.rotation = 0
        touchesChanged()
    }
}

/// What slides off the screen when the park comes forward: the text above it up, the tiles under it down.
private struct ParkSlides: ViewModifier {
    enum Way { case up, down }
    @Environment(ParkMotion.self) private var motion: ParkMotion?
    let way: Way

    func body(content: Content) -> some View {
        let away = motion?.isImmersed == true
        content
            .offset(y: away ? (way == .up ? -500 : 1_400) : 0)
            .opacity(away ? 0 : 1)
            .allowsHitTesting(!away)
            .rpplAnimation(.easeInOut(duration: 0.6), value: away)
    }
}

extension View {
    /// Slides away, up or down, while the park of the surrounding `ParkSceneScaffold` is in front.
    func parkSlidesUp() -> some View { modifier(ParkSlides(way: .up)) }
    func parkSlidesDown() -> some View { modifier(ParkSlides(way: .down)) }
}

/// How far the phone is tilted from the way it was held a moment ago, as degrees to turn the view. Asks for no permission.
private final class TiltMeter {
    private let manager = CMMotionManager()
    private var rest: SIMD2<Double>?
    private var turn: SIMD2<Double>

    /// Starts from the view that is shown, so it glides back to the middle instead of jumping.
    init(from turn: SIMD2<Double>) {
        self.turn = turn
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates()
    }

    isolated deinit { manager.stopDeviceMotionUpdates() }

    /// Whether the sensor lies upright (its long axis up), kept between the margins so a phone lying flat does not flip.
    private var isUpright: Bool?

    /// On the unfolded iPhone Duo the window and the sensor disagree (measured 2026-12-30): a wide window with the sensor
    /// upright, and after turning it a tall window with the sensor on its side. A phone that is not unfolded has a wide
    /// window with the sensor on its side, or a tall one with the sensor upright.
    private func windowDisagrees(_ gravity: CMAcceleration, windowSize: CGSize) -> Bool {
        let lead = abs(gravity.y) - abs(gravity.x)
        let before = isUpright
        if lead > 0.3 { isUpright = true } else if lead < -0.3 { isUpright = false }
        // A change of the axes would put the slow rest position on the wrong axis.
        if before != isUpright { rest = nil }
        guard let isUpright, windowSize.width != windowSize.height else { return false }
        return (windowSize.width > windowSize.height) == isUpright
    }

    /// Right and up of the screen from the sensor alone: the screen's up is the sensor axis nearest to up in the world,
    /// which is how the system turns the window.
    private func uprightAxes(_ gravity: CMAcceleration) -> SIMD2<Double> {
        if abs(gravity.y) >= abs(gravity.x) {
            gravity.y < 0 ? SIMD2(gravity.x, gravity.y) : SIMD2(-gravity.x, -gravity.y)
        } else {
            gravity.x < 0 ? SIMD2(gravity.y, -gravity.x) : SIMD2(-gravity.y, gravity.x)
        }
    }

    func read(step: Double, orientation: UIInterfaceOrientation?, windowSize: CGSize) -> SIMD2<Double> {
        var wanted = SIMD2<Double>()
        if let motion = manager.deviceMotion {
            let gravity = motion.gravity
            // Right and up of the screen, whichever way it is held.
            let now: SIMD2<Double>
            if windowDisagrees(gravity, windowSize: windowSize) {
                now = uprightAxes(gravity)
            } else {
                now = switch orientation {
                case .landscapeLeft: SIMD2(gravity.y, -gravity.x)
                case .landscapeRight: SIMD2(-gravity.y, gravity.x)
                case .portraitUpsideDown: SIMD2(-gravity.x, -gravity.y)
                default: SIMD2(gravity.x, gravity.y)
                }
            }
            let before = rest ?? now
            // The rest position follows slowly, so any way of holding the phone becomes the straight view.
            rest = before + (now - before) * (1 - exp(-step * 0.3))
            wanted = ((now - before) * SIMD2(50, 28)).clamped(lowerBound: SIMD2(-14, -7), upperBound: SIMD2(14, 7))
        }
        turn += (wanted - turn) * (1 - exp(-step * 9))
        return turn
    }
}
