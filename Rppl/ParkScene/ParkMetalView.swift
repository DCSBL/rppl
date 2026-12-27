import Metal
import RpplCore
import SwiftUI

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

/// The park of a whole screen, straight from the GPU to the display. Weather and water keep moving while the screen shows.
/// The ground, the costly half, gets half as many frames as rain and snow unless the park turns.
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

final class ParkDisplay: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    private var stage: ParkStage?
    private var motion: ParkMotion?
    private var scale = 1.0
    private var reduceMotion = false
    private var link: CADisplayLink?
    /// The ground of the last frame, before the lens.
    private var sharp: MTLTexture?
    private var drawn: Drawn?
    /// Pixels a point of `sharp`, and what the GPU can keep up with while the park moves.
    private var sharpScale = 0.0
    private var movingScale = ParkRequest.groundScale
    /// Frames the park has not moved.
    private var rested = 0

    private var time = 0.0
    /// Degrees a finger turned the park; springs back.
    private var turned = 0.0
    /// Seconds of flight; only counts while the park is in view and nobody holds it.
    private var flown = 0.0

    /// What the picture on screen was made from.
    private struct Drawn: Equatable {
        var turn: Double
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
        (layer as? CAMetalLayer)?.drawableSize = CGSize(width: stage.request.size.x * scale, height: stage.request.size.y * scale)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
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
        let isStill = reduceMotion || process.isLowPowerModeEnabled || !stage.request.hasPark
            || process.thermalState == .serious || process.thermalState == .critical
        if !isStill {
            time += step
            // Held still by a finger, the flight waits.
            if motion?.flies == true, motion?.drag == nil, progress < 0.5 { flown += step }
        }
        // The park gives way less and less, and swings back when it is let go.
        if let drag = motion?.drag {
            turned = -Self.reach * tanh(drag / 260)
        } else {
            turned = abs(turned) < 0.02 ? 0 : turned * exp(-step * 5)
        }
        let flight = motion?.flies == true ? Self.sweep * sin(2 * .pi * flown / Self.sweepSeconds) : 0
        draw(stage, Drawn(
            turn: turned + flight, time: time, tilesTop: reduceMotion ? .infinity : zones.footerTop - scrolled,
            dim: 0.15 * progress
        ))
    }

    /// Fewer pixels for the ground when a frame takes the GPU too long: on a moving park a stutter shows, those do not.
    private func adapt(_ seconds: Double) {
        if seconds > 0.011 { movingScale = max(1, movingScale - 0.1) }
    }

    private func draw(_ stage: ParkStage, _ next: Drawn) {
        // What nobody sees is not drawn.
        let isTurning = drawn.map { abs($0.turn - next.turn) > 0.02 } ?? true, isCovered = next.tilesTop <= 0
        let movesGround = isTurning || (!isCovered && next.time - groundTime > 0.025)
        let sky = stage.request.sky
        let falls = (sky.rain > 0 || sky.snow > 0) && drawn?.time != next.time
        rested = movesGround ? 0 : rested + 1
        // Once it lies still it gets all its pixels.
        let settles = rested == 20 && sharpScale < ParkRequest.groundScale
        guard movesGround || settles || falls || drawn?.tilesTop != next.tilesTop || drawn?.dim != next.dim else { return }
        guard let layer = layer as? CAMetalLayer, layer.drawableSize.width > 0, let renderer = ParkRenderer.shared else { return }
        let request = stage.request
        // The lap stays with ground that is not drawn again.
        var next = next
        if !movesGround, !settles, let drawn { next.turn = drawn.turn }
        let ground = movesGround ? movingScale : settles ? ParkRequest.groundScale : sharpScale
        let width = Int(request.size.x * ground), height = Int(request.size.y * ground)
        if sharp?.width != width || sharp?.height != height { sharp = renderer.groundCanvas(width: width, height: height) }
        guard let sharp, let commands = renderer.makeCommands(), let drawable = layer.nextDrawable() else { return }
        let moment = request.moment(
            camera: stage.camera.turned(by: SIMD2(next.turn, 0)), time: next.time, scale: scale, ground: ground,
            tilesTop: next.tilesTop, dim: next.dim
        )
        if movesGround || settles {
            renderer.drawGround(stage.ground, uniforms: moment.uniforms, to: sharp, in: commands)
            sharpScale = ground
            groundTime = next.time
        }
        renderer.drawPicture(moment, ground: sharp, to: drawable.texture, in: commands)
        if movesGround {
            commands.addCompletedHandler { [weak self] done in
                let seconds = done.gpuEndTime - done.gpuStartTime
                Task { @MainActor [weak self] in self?.adapt(seconds) }
            }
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
