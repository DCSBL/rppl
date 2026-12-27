import Foundation

/// What stands in the park and falls from its sky, as triangles for the GPU (`parkStroke` in the app's `ParkShader`),
/// drawn over the ground with the same camera so the two never drift apart.
///
/// Three values a corner: its place in the picture with how far it is from the middle of its line (all in points),
/// its colour, and half the width of the line with the softness of its edge.
public struct ParkDrawing: Sendable {
    public private(set) var corners: [SIMD4<Float>] = []

    private let scene: ParkScene
    private let sky: SkyScene
    private let camera: ParkCamera
    private let zones: ParkTextZones
    private let time: Double
    private let light: ParkLight
    /// Nil when the land is drawn: the water lies around the cable there.
    private let water: ParkWater?
    /// Below this the park is out of focus, behind tiles.
    private let tilesTop: Double

    /// Points a line reaches past its edge, for antialiasing.
    private static let margin = 0.75

    public init(
        scene: ParkScene, sky: SkyScene, camera: ParkCamera, zones: ParkTextZones, time: Double, hasGround: Bool = true,
        water: ParkWater? = nil, tilesTop: Double = .infinity
    ) {
        self.scene = scene
        self.sky = sky
        self.camera = camera
        self.zones = zones
        self.time = time
        self.water = water
        self.tilesTop = tilesTop
        light = ParkLight(sky)
        if hasGround { addShadows() }
        addLap()
        for towers in cables { addCable(towers) }
        // Far towers first.
        for tower in cables.joined().sorted(by: { camera.project($0.foot).scale < camera.project($1.foot).scale }) { add(tower) }
        fadeOutBehindHeader()
        if sky.snow > 0 { addSnow() }
        if sky.rain > 0 { addRain() }
    }

    // MARK: Lines

    /// Points a line is out of focus at this height, at least `feather`.
    private func softness(at point: SIMD2<Double>, feather: Double) -> Double {
        max(feather, ParkTextZones.tileBlur * Self.smooth((point.y - tilesTop) / 40 + 0.5))
    }

    private static func smooth(_ part: Double) -> Double {
        let part = min(1, max(0, part))
        return part * part * (3 - 2 * part)
    }

    /// A line through `points`; one colour, or one for each point.
    private mutating func line(
        _ points: [SIMD2<Double>], width: Double, _ colors: [SIMD4<Double>], feather: Double = 0, closed: Bool = false
    ) {
        guard points.count > 1 else { return }
        let count = points.count, half = width / 2, softs = points.map { softness(at: $0, feather: feather) }
        func normal(_ from: Int, _ to: Int) -> SIMD2<Double>? {
            let step = points[to] - points[from], length = hypot(step.x, step.y)
            return length > 0.001 ? SIMD2(-step.y, step.x) / length : nil
        }
        // Both sides of the line at every point, on the bisector of a bend.
        let asides = (0..<count).map { index -> SIMD2<Double> in
            let before = index > 0 ? normal(index - 1, index) : closed ? normal(count - 1, 0) : nil
            let after = index + 1 < count ? normal(index, index + 1) : closed ? normal(count - 1, 0) : nil
            guard let one = before ?? after, let other = after ?? before else { return SIMD2() }
            let sum = one + other, length = hypot(sum.x, sum.y)
            guard length > 0.001 else { return one }
            let middle = sum / length
            return middle / max(0.5, (middle * one).sum())
        }
        for index in 0..<(closed ? count : count - 1) {
            let next = (index + 1) % count
            func edge(_ index: Int, _ side: Double) -> (SIMD2<Double>, SIMD2<Double>) {
                let reach = (half + max(softs[index], Self.margin)) * side
                return (points[index] + asides[index] * reach, SIMD2(0, reach))
            }
            quad(
                edge(index, -1), edge(index, 1), edge(next, -1), edge(next, 1),
                colors[index % colors.count], colors[next % colors.count], half: half, soft: SIMD2(softs[index], softs[next])
            )
        }
    }

    private mutating func dot(_ point: SIMD2<Double>, radius: Double, _ color: SIMD4<Double>, feather: Double = 0) {
        let soft = softness(at: point, feather: feather), reach = radius + max(soft, Self.margin)
        func corner(_ x: Double, _ y: Double) -> (SIMD2<Double>, SIMD2<Double>) { (point + SIMD2(x, y) * reach, SIMD2(x, y) * reach) }
        quad(corner(-1, -1), corner(1, -1), corner(-1, 1), corner(1, 1), color, color, half: radius, soft: SIMD2(soft, soft))
    }

    private mutating func quad(
        _ first: (SIMD2<Double>, SIMD2<Double>), _ second: (SIMD2<Double>, SIMD2<Double>),
        _ third: (SIMD2<Double>, SIMD2<Double>), _ fourth: (SIMD2<Double>, SIMD2<Double>),
        _ start: SIMD4<Double>, _ end: SIMD4<Double>, half: Double, soft: SIMD2<Double>
    ) {
        let near = SIMD4<Float>(Float(half), Float(soft.x), 0, 0), far = SIMD4<Float>(Float(half), Float(soft.y), 0, 0)
        for (corner, isFar) in [(first, false), (second, false), (third, true), (second, false), (third, true), (fourth, true)] {
            corners.append(SIMD4<Float>(SIMD4(corner.0.x, corner.0.y, corner.1.x, corner.1.y)))
            corners.append(SIMD4<Float>(isFar ? end : start))
            corners.append(isFar ? far : near)
        }
    }

    /// The cable of another lake can reach up to the title: it fades out there, where the ground is out of focus.
    private mutating func fadeOutBehindHeader() {
        for index in stride(from: 0, to: corners.count, by: 3) {
            corners[index + 1].w *= Float(Self.smooth(Double(corners[index].y) / max(zones.headerBottom, 1) * 2 - 1))
        }
    }

    private func project(_ points: [SIMD3<Double>]) -> [SIMD2<Double>] { points.map { camera.project($0).point } }

    private func color(_ value: SIMD3<Double>, _ opacity: Double = 1) -> SIMD4<Double> { SIMD4(value, opacity) }

    private func black(_ opacity: Double) -> SIMD4<Double> { SIMD4(0, 0, 0, opacity) }

    // MARK: Park

    /// The average lap: one calm white line on the water. Its soft dark edge keeps it visible on glitter and snow.
    private mutating func addLap() {
        guard !scene.lap.isEmpty else { return }
        let marks = scene.lap.map { camera.project(SIMD3($0, 0)) }, points = marks.map(\.point)
        let width = min(5.5, max(3, marks.map(\.scale).reduce(0, +) / Double(marks.count) * 2.6))
        line(points, width: width + 5, [black(0.42)], feather: 3.5, closed: true)
        line(points, width: width + 1.6, [black(0.4)], closed: true)
        line(points, width: width, [SIMD4(1, 1, 1, 1)], closed: true)
    }

    private var steel: SIMD3<Double> {
        (SIMD3(0.93, 0.95, 0.97) * 0.7 + light.tint * 0.3) * (0.38 + 0.62 * light.day)
    }

    private var cables: [[ParkTower]] { [scene.towers] + scene.otherCables }

    private mutating func addCable(_ towers: [ParkTower]) {
        guard towers.count > 1 else { return }
        var points: [SIMD3<Double>] = []
        // Between two towers it runs back the way it came: one line, both ends on a wheel.
        let isLoop = towers.count > 2
        for (index, tower) in towers.enumerated() where isLoop || index == 0 {
            let next = towers[(index + 1) % towers.count]
            for step in 0..<(isLoop ? 12 : 13) {
                let part = Double(step) / 12
                var point = tower.wheel + (next.wheel - tower.wheel) * part
                point.z -= 4 * part * (1 - part)
                points.append(point)
            }
        }
        let shown = project(points)
        line(shown, width: 1.8, [black(0.3)], closed: isLoop)
        line(shown, width: 0.8, [color(steel, 0.85)], closed: isLoop)
    }

    private mutating func add(_ tower: ParkTower) {
        if let frame = tower.frame { return add(frame, under: tower.wheel) }
        let steel = steel, scale = camera.project(tower.wheel).scale
        addLattice(from: tower.foot, to: tower.top, widths: (1.05, 0.6), bays: 12, foot: steel * 0.55)
        addLattice(from: tower.joint, to: tower.tip, widths: (0.75, 0.6), bays: 7, foot: steel)
        let rim = project((0..<24).map { step in
            let angle = Double(step) / 12 * .pi
            return tower.wheel + SIMD3(cos(angle), sin(angle), 0) * 2.5
        })
        dot(camera.project(tower.wheel).point, radius: 1.5 * scale, color(steel * 0.55, 0.75))
        line(rim, width: max(1.1, 0.5 * scale), [color(steel)], closed: true)
    }

    private mutating func add(_ frame: ParkTowerFrame, under wheel: SIMD3<Double>) {
        let steel = steel, scale = camera.project(wheel).scale, up = SIMD3(0, 0, 1.0)
        let bar = max(0.8, 0.34 * scale)
        if water?.contains(SIMD2(frame.float.x, frame.float.y)) ?? true {
            // The float: a black drum with a post.
            let rubber = steel * 0.14
            dot(camera.project(frame.float + up * 0.5).point, radius: 1.5 * scale, color(rubber))
            line(project([frame.float + up, frame.float + up * 4]), width: bar, [color(rubber)])
            for end in frame.crossbar { line(project([end, frame.float + up]), width: bar * 0.7, [color(steel)]) }
        }
        for foot in frame.feet {
            addLattice(from: foot, to: wheel - up, widths: (0.5, 0.35), bays: 10, foot: steel * 0.55, isLadder: true)
        }
        line(project(frame.crossbar), width: bar, [color(steel * 0.8)])
        // The platform under the wheel, and the wheel upright in line with the cable.
        let across = (frame.feet[1] - frame.feet[0]) / 8, along = (frame.float - SIMD3(wheel.x, wheel.y, 0)) / 7
        line(project([wheel - up * 2.2 - across * 1.4, wheel - up * 2.2 + across * 1.4]), width: 0.7 * scale, [color(steel * 0.7)])
        let rim = project((0..<16).map { step in
            let angle = Double(step) / 8 * .pi
            return wheel + (along * cos(angle) + up * sin(angle)) * 1.1
        })
        line(rim, width: max(1.1, 0.5 * scale), [color(steel)], closed: true)
    }

    /// Two chords with cross bracing, or rungs for a ladder; `widths` are half widths in metres at both ends.
    private mutating func addLattice(
        from start: SIMD3<Double>, to end: SIMD3<Double>, widths: (Double, Double), bays: Int, foot: SIMD3<Double>,
        isLadder: Bool = false
    ) {
        let near = camera.project(start), far = camera.project(end), steel = steel
        let along = far.point - near.point, length = max(1, hypot(along.x, along.y))
        let aside = SIMD2(-along.y, along.x) / length, scale = (near.scale + far.scale) / 2
        func at(_ part: Double, _ side: Double) -> SIMD2<Double> {
            let half = (widths.0 + (widths.1 - widths.0) * part) * (near.scale + (far.scale - near.scale) * part)
            return near.point + along * part + aside * half * side
        }
        func shade(_ part: Double) -> SIMD4<Double> { color(foot + (steel - foot) * min(1, part / 0.45)) }
        line([near.point, far.point], width: (widths.0 + widths.1) * 1.25 * scale, [black(0.26)])
        var side = -1.0
        for bay in 0..<bays {
            let from = Double(bay) / Double(bays), to = Double(bay + 1) / Double(bays)
            line([at(isLadder ? to : from, side), at(to, -side)], width: max(0.35, 0.17 * scale), [shade(from), shade(to)])
            side = -side
        }
        for side in [-1.0, 1] {
            line([0, 0.45, 1].map { at($0, side) }, width: max(0.8, 0.34 * scale), [0, 0.45, 1].map(shade))
        }
    }

    private mutating func addShadows() {
        guard sky.sunAltitude > 1, sky.cloud < 0.9 else { return }
        let sun = ParkUniforms.shineDirection(sky), reach = min(3, 1 / max(0.01, sun.z))
        let dark = black(0.5 * min(1, (0.9 - sky.cloud) / 0.4))
        func shadow(_ point: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(point.x - sun.x * reach * point.z, point.y - sun.y * reach * point.z, 0)
        }
        for tower in cables.joined() {
            let scale = camera.project(tower.foot).scale
            if let frame = tower.frame {
                for foot in frame.feet { line(project([foot, shadow(tower.wheel)]), width: max(0.9, scale * 0.9), [dark]) }
                continue
            }
            line(project([shadow(tower.foot), shadow(tower.top)]), width: max(1, scale * 1.5), [dark])
            line(project([shadow(tower.joint), shadow(tower.wheel)]), width: max(0.9, scale * 1.1), [dark])
        }
    }

    // MARK: Weather

    /// Three layers between you and the ground: near ones are bigger, softer and shift more when the view turns.
    private struct Layer {
        let count: Double
        let size: Double
        let speed: Double
        let opacity: Double
        let depth: Double
    }

    /// Wind across the picture, in m/s to the right.
    private var crosswind: Double { sin((sky.windFrom + 180 - camera.heading) * .pi / 180) * sky.windKmh / 3.6 }

    private mutating func addSnow() {
        let turn = camera.turn / 6, crosswind = crosswind
        for layer in [
            Layer(count: 230, size: 0.95, speed: 26, opacity: 0.6, depth: 8),
            Layer(count: 75, size: 1.9, speed: 46, opacity: 0.75, depth: 22),
            Layer(count: 16, size: 8, speed: 95, opacity: 0.34, depth: 70),
        ] {
            var random = SeededRandom(seed: sky.seed &+ UInt32(layer.count))
            for _ in 0..<Int(layer.count * camera.size.x * camera.size.y / 120_000 * sky.snow) {
                let across = random.next(), down = random.next(), pace = 0.6 + random.next() * 0.8, sway = random.next() * 6.3
                let drift = time * crosswind * layer.speed / 16 + sin(time * 0.7 + sway) * layer.size * 4 - turn.x * layer.depth
                let x = wrapped(across * (camera.size.x + 60) + drift, camera.size.x + 60) - 30
                let y = wrapped(down * (camera.size.y + 60) + time * layer.speed * pace - turn.y * layer.depth, camera.size.y + 60) - 30
                // The nearest flakes are out of focus.
                dot(
                    SIMD2(x, y), radius: layer.size * pace, SIMD4(1, 1, 1, layer.opacity * (isOnText(y) ? 0.3 : 1)),
                    feather: layer.size > 4 ? 5 : 0
                )
            }
        }
    }

    private mutating func addRain() {
        let slant = min(0.5, max(-0.5, crosswind * 0.045)), turn = camera.turn / 6
        for layer in [
            Layer(count: 150, size: 9, speed: 420, opacity: 0.26, depth: 8),
            Layer(count: 60, size: 22, speed: 760, opacity: 0.30, depth: 22),
            Layer(count: 9, size: 62, speed: 1_500, opacity: 0.16, depth: 70),
        ] {
            var random = SeededRandom(seed: sky.seed &+ UInt32(layer.count))
            for _ in 0..<Int(layer.count * camera.size.x * camera.size.y / 120_000 * sky.rain) {
                let fall = time * layer.speed * (0.8 + random.next() * 0.4)
                let y = wrapped(random.next() * (camera.size.y + 90) + fall - turn.y * layer.depth, camera.size.y + 90) - 60
                let x = wrapped(random.next() * (camera.size.x + 80) + fall * slant - turn.x * layer.depth, camera.size.x + 80) - 40
                line(
                    [SIMD2(x, y), SIMD2(x + layer.size * slant, y + layer.size)], width: 0.6 + layer.size / 34,
                    [SIMD4(0.87, 0.93, 0.97, layer.opacity * (isOnText(y) ? 0.5 : 1))]
                )
            }
        }
    }

    private func isOnText(_ y: Double) -> Bool { y < zones.headerBottom || y > zones.footerTop }

    private func wrapped(_ value: Double, _ length: Double) -> Double {
        let rest = value.truncatingRemainder(dividingBy: length)
        return rest < 0 ? rest + length : rest
    }
}
