import Foundation

/// Looks down on a `ParkScene`, steep enough that no horizon comes into view.
public struct ParkCamera: Equatable, Sendable {
    /// Size of the picture, in points.
    public let size: SIMD2<Double>
    /// Point of the picture the camera looks straight at.
    public let middle: SIMD2<Double>
    /// Degrees clockwise from north.
    public let heading: Double
    /// Degrees away from straight down.
    public let pitch: Double
    public let eye: SIMD3<Double>
    public let forward: SIMD3<Double>
    public let right: SIMD3<Double>
    public let up: SIMD3<Double>
    /// Points per metre at one metre distance.
    public let focal: Double
    /// Degrees this view is turned to the side (x) and leaned over (y) from the session's own view.
    public let turn: SIMD2<Double>

    private let target: SIMD2<Double>
    private let distance: Double
    /// Metres east and north the view moved from the session's own, by a finger.
    private let shift: SIMD2<Double>

    private static let fieldOfView = 28.0
    /// About the open part of a card and of the detail (minX, minY, maxX, maxY). The angle is picked for this frame and
    /// not the real one, so a session looks the same way on its card and on its detail.
    private static let usualFrame = SIMD4(20.0, 0, 350, 110)

    init(
        size: SIMD2<Double>, middle: SIMD2<Double>, target: SIMD2<Double>, heading: Double, pitch: Double, distance: Double,
        turn: SIMD2<Double> = SIMD2(), shift: SIMD2<Double> = SIMD2()
    ) {
        self.size = size
        self.middle = middle
        self.target = target
        self.heading = heading
        self.pitch = pitch
        self.distance = distance
        self.turn = turn
        self.shift = shift
        let turn = heading * .pi / 180, lean = pitch * .pi / 180
        forward = SIMD3(sin(turn) * sin(lean), cos(turn) * sin(lean), -cos(lean))
        right = SIMD3(cos(turn), -sin(turn), 0)
        up = SIMD3(sin(turn) * cos(lean), cos(turn) * cos(lean), sin(lean))
        eye = SIMD3(target, 0) - forward * distance
        focal = size.x / 2 / tan(Self.fieldOfView * .pi / 360)
    }

    /// The view that shows the scene largest between the text. Facing the sun wins from a
    /// little larger, and `seed` picks between views that are about as good, so sessions at one park differ.
    public init(scene: ParkScene, sky: SkyScene, size: SIMD2<Double>, zones: ParkTextZones) {
        let marks = scene.landmarks, pitch = 52 + Double(sky.seed % 9)
        let views = stride(from: 0.0, to: 360, by: 15).map { heading in
            let frame = Self.usualFrame
            let camera = Self.fitted(marks, size: SIMD2(370, 110), frame: frame, heading: heading, pitch: pitch)
            let box = Self.bounds(marks, in: camera)
            let fill = (box.z - box.x) / (frame.z - frame.x) + 0.6 * (box.w - box.y) / (frame.w - frame.y)
            return (heading: heading, score: fill + (camera.sunX(sky) == nil ? 0 : 0.6))
        }
        let best = views.map(\.score).max() ?? 0
        let good = views.filter { $0.score > best - 0.2 }
        self = Self.fitted(
            marks, size: size, frame: zones.frame(width: size.x, height: size.y), heading: good[Int(sky.seed) % good.count].heading, pitch: pitch
        )
    }

    /// The session's view, seen from this many degrees further round the park and further over it.
    /// `zoom` above 1 comes closer, below 1 goes further away; the view stays on the same spot.
    /// `shift` moves the view over the ground, in metres east and north; `recenter` (0...1) brings the park from the open
    /// part of the screen to the middle of all of it.
    public func turned(by turn: SIMD2<Double>, zoom: Double = 1, shift: SIMD2<Double> = SIMD2(), recenter: Double = 0) -> ParkCamera {
        ParkCamera(
            size: size, middle: middle + (size / 2 - middle) * recenter, target: target - self.shift + shift,
            heading: heading - self.turn.x + turn.x,
            // 63 is the furthest ahead the view looks without a horizon, 0 looks straight down; a little beyond both is for
            // a finger that pulls past the end, which gives way and springs back.
            pitch: min(75, max(-12, pitch - self.turn.y + turn.y)), distance: distance / max(0.1, zoom), turn: turn, shift: shift
        )
    }

    /// How far this view can come closer, with the park in the middle of the whole picture, before `marks` leave it:
    /// `margin` points at the sides, and no more than `height` (0...1) of the picture's height.
    public func zoomToFit(_ marks: [SIMD3<Double>], margin: Double = 28, height: Double = 0.7) -> Double {
        let points = marks.map { project($0).point }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let top = points.map(\.y).min(), let bottom = points.map(\.y).max() else { return 1 }
        let wide = max(1, right - left), tall = max(1, bottom - top)
        return min((size.x - 2 * margin) / wide, size.y * height / tall)
    }

    /// Metres one point of the picture is, where the view is centred.
    public var metersPerPoint: Double { distance / focal }

    /// Where a point of the scene lands in the picture, and how many points a metre is there.
    public func project(_ point: SIMD3<Double>) -> (point: SIMD2<Double>, scale: Double) {
        let ray = point - eye
        let scale = focal / max(1, Self.dot(ray, forward))
        return (SIMD2(middle.x + Self.dot(ray, right) * scale, middle.y - Self.dot(ray, up) * scale), scale)
    }

    /// How far right the sunlight or moonlight comes in, as a share of the width; nil behind clouds, or with the sun behind
    /// the camera or just set.
    /// It moves with the real direction but keeps to the trailing side, clear of the text. A turn moves it like everything
    /// else that far away; whether there is a sun depends on the session's own view, so it never pops up or goes out.
    public func sunX(_ sky: SkyScene) -> Double? {
        guard sky.cloud < 0.95 else { return nil }
        // All the way round the sun slides out of the picture on one side and comes back on the other: smoothly, never in a jump.
        let wrapped = (turn.x + 540).truncatingRemainder(dividingBy: 360) - 180
        let near = min(80, max(-80, wrapped))
        let turned = tan(near * .pi / 180) * focal / size.x + (wrapped - near) / 10
        // The moon always hangs on that side.
        if sky.hasMoon { return 0.8 - turned }
        let side = (sky.sunAzimuth - heading + turn.x + 540).truncatingRemainder(dividingBy: 360) - 180
        guard sky.sunAltitude > -3, (-25...80).contains(side) else { return nil }
        return 0.72 + 0.2 * min(1, max(0, (side + 10) / 80)) - turned
    }

    private static func fitted(
        _ marks: [SIMD3<Double>], size: SIMD2<Double>, frame: SIMD4<Double>, heading: Double, pitch: Double
    ) -> ParkCamera {
        let middle = SIMD2(frame.x + frame.z, frame.y + frame.w) / 2
        let room = SIMD2(max(1, frame.z - frame.x), max(1, frame.w - frame.y))
        let average = marks.reduce(SIMD3<Double>(), +) / Double(marks.count)
        var camera = ParkCamera(size: size, middle: middle, target: SIMD2(average.x, average.y), heading: heading, pitch: pitch, distance: 800)
        for _ in 0..<12 {
            let box = bounds(marks, in: camera)
            let off = SIMD2(box.x + box.z, box.y + box.w) / 2 - middle
            let scale = camera.focal / camera.distance
            let ahead = SIMD2(sin(heading * .pi / 180), cos(heading * .pi / 180))
            let target = camera.target + SIMD2(camera.right.x, camera.right.y) * (off.x / scale)
                - ahead * (off.y / scale / cos(pitch * .pi / 180))
            let grow = max((box.z - box.x) / room.x, (box.w - box.y) / room.y)
            camera = ParkCamera(
                size: size, middle: middle, target: target, heading: heading, pitch: pitch,
                distance: min(4_000, max(120, camera.distance * grow))
            )
        }
        return camera
    }

    private static func bounds(_ marks: [SIMD3<Double>], in camera: ParkCamera) -> SIMD4<Double> {
        let points = marks.map { camera.project($0).point }
        let xs = points.map(\.x), ys = points.map(\.y)
        return SIMD4(xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0)
    }

    private static func dot(_ left: SIMD3<Double>, _ right: SIMD3<Double>) -> Double {
        (left * right).sum()
    }
}
