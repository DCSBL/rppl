import RpplCore
import SwiftUI

/// What stands in the park and falls from its sky, drawn over the ground with the same camera.
struct ParkOverlay {
    let scene: ParkScene
    let sky: SkyScene
    let camera: ParkCamera
    let zones: ParkTextZones
    let time: Double
    let tilt: SIMD2<Double>

    private var light: ParkLight { ParkLight(sky) }

    func draw(in context: GraphicsContext, hasGround: Bool) {
        if hasGround { drawShadows(in: context) }
        drawLap(in: context)
        drawCable(in: context)
        // Far towers first.
        for tower in scene.towers.sorted(by: { camera.project($0.foot).scale < camera.project($1.foot).scale }) {
            draw(tower, in: context)
        }
        if sky.snow > 0 { drawSnow(in: context) }
        if sky.rain > 0 { drawRain(in: context) }
    }

    /// The average lap: one calm line on the water, with a soft dark edge that keeps it visible on snow.
    func drawLap(in context: GraphicsContext) {
        guard !scene.lap.isEmpty else { return }
        let line = path(scene.lap.map { SIMD3($0, 0) }, closed: true)
        let scales = scene.lap.map { camera.project(SIMD3($0, 0)).scale }
        let width = min(5, max(2.2, scales.reduce(0, +) / Double(scales.count) * 2.3))
        stroke(line, .black.opacity(0.14), width + 5, in: context)
        stroke(line, .black.opacity(0.24), width + 2, in: context)
        stroke(line, color(mix(SIMD3(1, 1, 1), light.tint, 0.2)), width, in: context)
    }

    // MARK: Towers

    private var steel: SIMD3<Double> { mix(SIMD3(0.93, 0.95, 0.97), light.tint, 0.3) * (0.38 + 0.62 * light.day) }

    private func drawCable(in context: GraphicsContext) {
        guard scene.towers.count > 1 else { return }
        var points: [SIMD3<Double>] = []
        for (index, tower) in scene.towers.enumerated() {
            let next = scene.towers[(index + 1) % scene.towers.count]
            for step in 0..<12 {
                let part = Double(step) / 12
                var point = tower.wheel + (next.wheel - tower.wheel) * part
                point.z -= 4 * part * (1 - part)
                points.append(point)
            }
        }
        let line = path(points, closed: true)
        stroke(line, .black.opacity(0.3), 1.8, in: context)
        stroke(line, color(steel).opacity(0.85), 0.8, in: context)
    }

    private func draw(_ tower: ParkTower, in context: GraphicsContext) {
        let lit = color(steel), scale = camera.project(tower.wheel).scale
        for stay in tower.stays { stroke(path([tower.top, stay]), lit.opacity(0.42), 0.6, in: context) }
        drawLattice(from: tower.foot, to: tower.top, widths: (1.05, 0.6), bays: 12, foot: color(steel * 0.55), in: context)
        drawLattice(from: tower.joint, to: tower.tip, widths: (0.75, 0.6), bays: 7, foot: lit, in: context)
        for side in [-1.2, 1.2] {
            stroke(path([tower.top, tower.tip + SIMD3(side, 0, 1)]), lit.opacity(0.85), 0.6, in: context)
        }
        let rim = path((0..<24).map { step in
            let angle = Double(step) / 12 * .pi
            return tower.wheel + SIMD3(cos(angle), sin(angle), 0) * 2.5
        }, closed: true)
        context.fill(rim, with: .color(color(steel * 0.55).opacity(0.75)))
        stroke(rim, lit, max(1.1, 0.5 * scale), in: context)
    }

    /// Two chords with cross bracing; `widths` are half widths in metres at both ends.
    private func drawLattice(
        from start: SIMD3<Double>, to end: SIMD3<Double>, widths: (Double, Double), bays: Int, foot: Color, in context: GraphicsContext
    ) {
        let near = camera.project(start), far = camera.project(end)
        let along = far.point - near.point, length = max(1, hypot(along.x, along.y))
        let aside = SIMD2(-along.y, along.x) / length
        func at(_ part: Double, _ side: Double) -> CGPoint {
            let half = (widths.0 + (widths.1 - widths.0) * part) * (near.scale + (far.scale - near.scale) * part)
            let point = near.point + along * part + aside * half * side
            return CGPoint(x: point.x, y: point.y)
        }
        let scale = (near.scale + far.scale) / 2
        var backing = Path(), braces = Path(), chords = Path()
        backing.addLines([at(0, -1.25), at(1, -1.25), at(1, 1.25), at(0, 1.25)])
        for bay in 0..<bays {
            let side: Double = bay.isMultiple(of: 2) ? -1 : 1
            braces.addLines([at(Double(bay) / Double(bays), side), at(Double(bay + 1) / Double(bays), -side), at(Double(bay + 1) / Double(bays), side)])
        }
        for side in [-1.0, 1] { chords.addLines([at(0, side), at(1, side)]) }
        context.fill(backing, with: .color(.black.opacity(0.26)))
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(stops: [.init(color: foot, location: 0), .init(color: color(steel), location: 0.45)]),
            startPoint: at(0, 0), endPoint: at(1, 0)
        )
        context.stroke(braces, with: shading, lineWidth: max(0.35, 0.17 * scale))
        context.stroke(chords, with: shading, lineWidth: max(0.8, 0.34 * scale))
    }

    private func drawShadows(in context: GraphicsContext) {
        guard sky.sunAltitude > 1, sky.cloud < 0.9 else { return }
        let sun = ParkUniforms.shineDirection(sky), reach = min(3, 1 / max(0.01, sun.z))
        let dark = Color.black.opacity(0.5 * min(1, (0.9 - sky.cloud) / 0.4))
        func shadow(_ point: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(point.x - sun.x * reach * point.z, point.y - sun.y * reach * point.z, 0)
        }
        for tower in scene.towers {
            let scale = camera.project(tower.foot).scale
            stroke(path([shadow(tower.foot), shadow(tower.top)]), dark, max(1, scale * 1.5), in: context)
            stroke(path([shadow(tower.joint), shadow(tower.wheel)]), dark, max(0.9, scale * 1.1), in: context)
        }
    }

    // MARK: Weather

    /// Three layers between you and the ground: near ones are bigger, softer and shift more with a tilt.
    private struct Layer {
        let count: Double
        let size: Double
        let speed: Double
        let opacity: Double
        let depth: Double
    }

    /// Wind across the picture, in m/s to the right.
    private var crosswind: Double { sin((sky.windFrom + 180 - camera.heading) * .pi / 180) * sky.windKmh / 3.6 }

    private func drawSnow(in context: GraphicsContext) {
        for layer in [
            Layer(count: 230, size: 0.95, speed: 26, opacity: 0.6, depth: 8),
            Layer(count: 75, size: 1.9, speed: 46, opacity: 0.75, depth: 22),
            Layer(count: 16, size: 8, speed: 95, opacity: 0.34, depth: 70),
        ] {
            var flakes = Path(), overText = Path()
            var random = SeededRandom(seed: sky.seed &+ UInt32(layer.count))
            for _ in 0..<Int(layer.count * camera.size.x * camera.size.y / 120_000 * sky.snow) {
                let across = random.next(), down = random.next(), pace = 0.6 + random.next() * 0.8, sway = random.next() * 6.3
                let radius = layer.size * pace
                let drift = time * crosswind * layer.speed / 16 + sin(time * 0.7 + sway) * layer.size * 4 - tilt.x * layer.depth
                let x = wrapped(across * (camera.size.x + 60) + drift, camera.size.x + 60) - 30
                let y = wrapped(down * (camera.size.y + 60) + time * layer.speed * pace - tilt.y * layer.depth, camera.size.y + 60) - 30
                let flake = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                if isOnText(y) { overText.addEllipse(in: flake) } else { flakes.addEllipse(in: flake) }
            }
            var soft = context
            // The nearest flakes are out of focus.
            if layer.size > 4 { soft.addFilter(.blur(radius: 3)) }
            soft.fill(flakes, with: .color(.white.opacity(layer.opacity)))
            soft.fill(overText, with: .color(.white.opacity(layer.opacity * 0.3)))
        }
    }

    private func drawRain(in context: GraphicsContext) {
        let slant = min(0.5, max(-0.5, crosswind * 0.045))
        for layer in [
            Layer(count: 150, size: 9, speed: 420, opacity: 0.26, depth: 8),
            Layer(count: 60, size: 22, speed: 760, opacity: 0.30, depth: 22),
            Layer(count: 9, size: 62, speed: 1_500, opacity: 0.16, depth: 70),
        ] {
            var drops = Path(), overText = Path()
            var random = SeededRandom(seed: sky.seed &+ UInt32(layer.count))
            for _ in 0..<Int(layer.count * camera.size.x * camera.size.y / 120_000 * sky.rain) {
                let fall = time * layer.speed * (0.8 + random.next() * 0.4)
                let y = wrapped(random.next() * (camera.size.y + 90) + fall - tilt.y * layer.depth, camera.size.y + 90) - 60
                let x = wrapped(random.next() * (camera.size.x + 80) + fall * slant - tilt.x * layer.depth, camera.size.x + 80) - 40
                let drop = [CGPoint(x: x, y: y), CGPoint(x: x + layer.size * slant, y: y + layer.size)]
                if isOnText(y) { overText.addLines(drop) } else { drops.addLines(drop) }
            }
            let width = 0.6 + layer.size / 34, water = Color(red: 0.87, green: 0.93, blue: 0.97)
            stroke(drops, water.opacity(layer.opacity), width, in: context)
            stroke(overText, water.opacity(layer.opacity * 0.5), width, in: context)
        }
    }

    private func isOnText(_ y: Double) -> Bool { y < zones.headerBottom || y > zones.footerTop }

    private func wrapped(_ value: Double, _ length: Double) -> Double {
        let rest = value.truncatingRemainder(dividingBy: length)
        return rest < 0 ? rest + length : rest
    }

    // MARK: Helpers

    private func path(_ points: [SIMD3<Double>], closed: Bool = false) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: camera.project($0).point.x, y: camera.project($0).point.y) })
            if closed { path.closeSubpath() }
        }
    }

    private func stroke(_ path: Path, _ color: Color, _ width: Double, in context: GraphicsContext) {
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private func mix(_ from: SIMD3<Double>, _ to: SIMD3<Double>, _ part: Double) -> SIMD3<Double> { from + (to - from) * part }

    private func color(_ value: SIMD3<Double>) -> Color { Color(red: value.x, green: value.y, blue: value.z) }
}
