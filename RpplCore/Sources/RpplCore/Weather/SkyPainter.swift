import Foundation

/// Size of a painting and where text goes on it, in points.
public struct SkyLayout: Hashable, Sendable {
    public var width: Double
    public var height: Double
    /// Where the water starts.
    public var horizon: Double
    /// White text stands above this line (leading side) and below `footerTop` (full width). The painting is
    /// darkened there just enough to read it.
    public var headerBottom: Double
    public var footerTop: Double
    /// Contrast white text gets on the painting.
    public var textContrast: Double

    public init(width: Double, height: Double, horizon: Double, headerBottom: Double, footerTop: Double, textContrast: Double = 4.6) {
        self.width = width
        self.height = height
        self.horizon = horizon
        self.headerBottom = headerBottom
        self.footerTop = footerTop
        self.textContrast = textContrast
    }
}

public struct SkyPainting: Equatable, Sendable {
    /// What a line on the water between the two text areas needs to stand out.
    public enum LineTone: Sendable {
        case light
        /// Light with the colour of a low sun.
        case warm
        case dark
    }

    public let width: Int
    public let height: Int
    public let lineTone: LineTone
    /// Opaque pixels, row by row.
    public let rgba: [UInt8]
}

/// Paints a `SkyScene`: sky, clouds and the water that mirrors them. Still, and the same for the same input.
public struct SkyPainter: Sendable {
    typealias RGB = SIMD3<Float>

    private let scene: SkyScene
    private let layout: SkyLayout
    private let scale: Float
    private let width: Int
    private let height: Int
    private let horizon: Float
    private let palette: Palette

    private let day: Float
    private let night: Float
    /// 1 around sunrise and sunset.
    private let lowSun: Float
    private let wet: Float
    private let cloud: Float
    private let overcast: Float
    private let glow: Float
    private let sun: SIMD2<Float>
    private let fog: Float
    private let haze: RGB

    public static func paint(_ scene: SkyScene, layout: SkyLayout, scale: Double = 1.5) -> SkyPainting {
        SkyPainter(scene, layout: layout, scale: scale).paint()
    }

    /// Four colours from the top of the sky to the near water, to show until the painting is ready.
    public static func gradient(_ scene: SkyScene) -> [SIMD3<Double>] {
        let palette = SkyPainter(scene, layout: SkyLayout(width: 1, height: 2, horizon: 1, headerBottom: 0, footerTop: 2), scale: 1).palette
        return [palette.zenith, palette.middle, palette.horizon, palette.deep].map { SIMD3<Double>($0) / 255 }
    }

    private init(_ scene: SkyScene, layout: SkyLayout, scale: Double) {
        self.scene = scene
        self.layout = layout
        self.scale = Float(scale)
        width = max(1, Int((layout.width * scale).rounded()))
        height = max(2, Int((layout.height * scale).rounded()))
        horizon = Float(min(max(layout.horizon * scale, 1), Double(height - 1)))

        let altitude = Float(scene.sunAltitude)
        day = smoothstep(-9, 10, altitude)
        night = 1 - smoothstep(-10, -3, altitude)
        lowSun = smoothstep(22, 2, altitude) * smoothstep(-9, -1, altitude)
        wet = max(Float(scene.rain), Float(scene.snow) * 0.8, scene.hasThunder ? 1 : 0)
        cloud = clamp(max(Float(scene.cloud), wet > 0.1 ? 0.72 + wet * 0.25 : 0))
        overcast = smoothstep(0.55, 1, cloud)
        glow = mix(1, 0.16, overcast) * smoothstep(-10, 0, altitude)
        sun = SIMD2(Float(scene.sunX) * Float(width), horizon - horizon * 0.76 * clamp(altitude / 46, -0.2, 1))
        fog = Float(scene.fog)
        palette = Palette(scene, day: day, overcast: overcast)
        haze = mix(palette.horizon, RGB(222, 228, 232), 0.5 * day)
    }

    private func paint() -> SkyPainting {
        var canvas = Canvas(width: width, height: height)
        let rows = Int(horizon.rounded(.up))
        for y in 0..<rows {
            for x in 0..<width { canvas[x, y] = skyColor(x: Float(x), y: Float(y)) }
        }
        for y in rows..<height {
            for x in 0..<width { canvas[x, y] = waterColor(x: Float(x), y: Float(y), sky: canvas, skyRows: rows) }
        }
        var random = SeededRandom(state: scene.seed &* 7_919 &+ 13)
        if scene.hasThunder { drawLightning(on: &canvas, random: &random) }
        if scene.rain > 0.1 { drawRaindrops(on: &canvas, random: &random) }
        if scene.snow > 0.1 { drawSnowflakes(on: &canvas, random: &random) }
        darkenBehindText(&canvas)
        return SkyPainting(width: width, height: height, lineTone: lineTone(canvas), rgba: canvas.rgba)
    }

    private func lineTone(_ canvas: Canvas) -> SkyPainting.LineTone {
        let bottom = min(height, max(rowsAbove(layout.footerTop), Int(horizon) + 1))
        let water = canvas.samples(rows: Int(horizon)..<bottom, columns: 0..<width)
        if let middle = water.dropFirst(water.count / 2).first, relativeLuminance(middle) > 0.3 { return .dark }
        return lowSun > 0.4 && overcast < 0.5 ? .warm : .light
    }

    private func rowsAbove(_ points: Double) -> Int {
        Int(min(max(Float(points) * scale, 0), Float(height)))
    }
}

// MARK: Sky

extension SkyPainter {
    private func skyColor(x: Float, y: Float) -> RGB {
        let down = y / horizon
        let up = 1 - down
        var color = down < 0.62
            ? mix(palette.zenith, palette.middle, down / 0.62)
            : mix(palette.middle, palette.horizon, powf((down - 0.62) / 0.38, 1.35))

        let sunDistance = hypotf(x - sun.x, y - sun.y)
        let halo = halo(sunDistance)
        color = mix(color, palette.sun, halo)

        if night > 0.3 {
            let star = noiseHash(Int32(x) &* 3 &+ 11, Int32(y) &* 5 &+ 3)
            if star > 0.9983 { color = mix(color, RGB(repeating: 255), (star - 0.9983) / 0.0017 * night * up) }
        }
        if scene.sunAltitude > -3 {
            let disc = smoothstep(13.5 * scale, 12 * scale, sunDistance)
            if disc > 0 {
                color = mix(color, mix(palette.sun, RGB(repeating: 255), 0.25), disc * (1 - overcast) * (1 - fog * 0.35))
            }
        }
        if cloud > 0.02 { color = withCloud(color, x: x, y: y, halo: halo) }
        if scene.rain > 0.1 {
            // Showers under the clouds, slanted by the wind.
            let curtain = fractalNoise(x / Float(width) * 7 - down * 0.03 * Float(scene.windKmh) + 3, 2.5, octaves: 3)
            let amount = smoothstep(0.42, 0.72, curtain) * smoothstep(0.42, 0.95, down) * 0.55 * wet
            color = mix(color, mix(palette.middle, palette.zenith, 0.55), amount)
        }
        if fog > 0.02 { color = mix(color, haze, fog * smoothstep(-0.1, 0.85, down) * 0.94) }
        return color
    }

    /// Light around the sun, 0...1.
    private func halo(_ sunDistance: Float) -> Float {
        let reach = sunDistance / (horizon * 0.8)
        return clamp((exp(-reach * reach * 5) * 0.55 + exp(-reach * reach * 40) * 0.4) * glow)
    }

    private func cloudDensity(x: Float, up: Float) -> Float {
        let depth = 1 / (up + 0.2)
        let stretch = 1 + Float(scene.windKmh) / 16
        return fractalNoise((x / Float(width) - 0.5) * depth * 3.7 / stretch + 40, depth * 2.1 + 7, octaves: 5)
    }

    private func withCloud(_ sky: RGB, x: Float, y: Float, halo: Float) -> RGB {
        let up = 1 - y / horizon
        let threshold = mix(0.74, 0.2, powf(cloud, 0.85))
        let density = cloudDensity(x: x, up: up)
        let amount = smoothstep(threshold, threshold + mix(0.2, 0.34, cloud), density) * smoothstep(0, 0.1, up + overcast * 0.1)
        guard amount > 0.004 else { return sky }
        // Lit where the cloud gets thinner toward the sun.
        let sunward = cloudDensity(x: x + (sun.x - x) * 0.035, up: up + (y - sun.y) / horizon * 0.03)
        let light = clamp(0.5 + (density - sunward) * 4.5 - (density - threshold) * 0.85)
        let brightness = mix(1, scene.hasThunder ? 0.42 : scene.snow > 0.1 ? 0.86 : 0.7, overcast)
        let lit = mix(mix(RGB(repeating: 255), palette.sun, 0.35 + lowSun * 0.65), RGB(120, 136, 176), night * 0.85)
        let shade = mix(mix(palette.middle, palette.zenith, 0.45), RGB(70, 82, 104), overcast * 0.35 * day)
        let body = mix(shade, mix(lit, palette.horizon, 0.15 + lowSun * 0.3), light * brightness)
        return mix(sky, mix(body, palette.sun, halo * 0.9), amount * mix(0.9, 0.97, overcast))
    }
}

// MARK: Water

extension SkyPainter {
    private func waterColor(x: Float, y: Float, sky: Canvas, skyRows: Int) -> RGB {
        let waterHeight = Float(height) - horizon
        let near = (y - horizon) / waterHeight
        let depth = 1 / (near + 0.07)
        let across = (x / Float(width) - 0.5) * depth
        let wind = clamp(Float(scene.windKmh) / 34)
        let fine = noise(across * 23 + 5, depth * 34) - 0.5
        let ripple = (noise(across * 9 + 30, depth * 15) - 0.5) * 0.65 + fine * 0.5
        let amplitude = (0.03 + wind * 0.34) * (0.35 + near)

        let mirrorY = horizon - near * horizon * 0.9 - 1 + ripple * amplitude * horizon
        let mirrorX = x + fine * amplitude * 60 * scale
        var color = sky[
            Int(clamp(mirrorX, 0, Float(width - 1))),
            Int(clamp(mirrorY, 0, Float(skyRows - 1)))
        ]
        color = mix(color, palette.deep, clamp(0.3 + near * 0.62))
        let crest = smoothstep(0.13, 0.5, ripple) * wind
        color = mix(color, mix(palette.horizon, RGB(repeating: 255), 0.2), crest * 0.3 * (1 - near * 0.5) * mix(0.35, 1, day))

        let offset = (x - sun.x) / (Float(width) * (0.028 + wind * 0.05 + near * 0.055))
        let glitter = exp(-offset * offset) * glow * smoothstep(-4, 2, Float(scene.sunAltitude)) * (1 - overcast * 0.8)
        if glitter > 0.01 {
            color = mix(color, palette.sun, clamp(glitter * (0.24 + smoothstep(-0.06, 0.4, ripple) * 0.8) * (1 - near * 0.72)))
        }
        if fog > 0.02 { color = mix(color, haze, fog * 0.8 * (1 - smoothstep(0, 0.75, near))) }
        return color
    }
}

// MARK: Weather on top

extension SkyPainter {
    private func drawLightning(on canvas: inout Canvas, random: inout SeededRandom) {
        let start = SIMD2(Float(width) * (0.7 + random.next() * 0.12), horizon * 0.3)
        let violet = RGB(206, 198, 255)
        canvas.glow(at: start, radius: horizon * 0.85, color: violet, opacity: 0.55, rows: 0..<Int(horizon))
        let bolt = lightningPath(from: start, length: horizon * 0.7, random: &random)
        let branch = lightningPath(from: bolt[bolt.count * 2 / 5], length: horizon * 0.22, random: &random)
        for (path, lineWidth, opacity) in [(bolt, Float(1.5), Float(1)), (branch, 0.8, 0.8)] {
            canvas.stroke(path, width: lineWidth * 9 * scale, color: violet, opacity: 0.1 * opacity)
            canvas.stroke(path, width: lineWidth * 4 * scale, color: violet, opacity: 0.22 * opacity)
            canvas.stroke(path, width: lineWidth * scale, color: RGB(255, 250, 240), opacity: opacity)
        }
        canvas.glow(
            at: SIMD2(bolt[bolt.count - 1].x, horizon), radius: 60 * scale, color: violet, opacity: 0.5, rows: Int(horizon)..<height
        )
    }

    private func lightningPath(from start: SIMD2<Float>, length: Float, random: inout SeededRandom) -> [SIMD2<Float>] {
        var path = [start]
        var point = start
        while point.y < start.y + length {
            point += SIMD2((random.next() - 0.5) * 13, 4 + random.next() * 9) * scale
            path.append(SIMD2(point.x, min(point.y, start.y + length)))
        }
        return path
    }

    /// Rings where drops hit the water; bigger closer by.
    private func drawRaindrops(on canvas: inout Canvas, random: inout SeededRandom) {
        for _ in 0..<Int(16 + scene.rain * 46) {
            let near = powf(random.next(), 0.8)
            let radius = (1.5 + near * 11 * (0.5 + random.next() * 0.6)) * scale
            canvas.ellipse(
                center: SIMD2(random.next() * Float(width), horizon + (Float(height) - horizon) * (0.05 + near * 0.95)),
                radii: SIMD2(radius, radius * 0.28),
                lineWidth: (0.6 + near * 0.5) * scale,
                color: RGB(232, 242, 248),
                opacity: 0.16 + 0.26 * random.next()
            )
        }
    }

    private func drawSnowflakes(on canvas: inout Canvas, random: inout SeededRandom) {
        for _ in 0..<Int(50 + scene.snow * 190) {
            let near = random.next()
            let radius = (0.5 + near * near * 2.1) * scale
            canvas.ellipse(
                center: SIMD2(random.next() * Float(width), random.next() * Float(height)),
                radii: SIMD2(radius * (1 + Float(scene.windKmh) / 40), radius),
                lineWidth: nil,
                color: RGB(repeating: 255),
                opacity: near > 0.9 ? 0.5 : 0.45 + near * 0.45
            )
        }
    }
}

// MARK: Text

extension SkyPainter {
    private static let ink = RGB(3, 18, 38)

    private func darkenBehindText(_ canvas: inout Canvas) {
        let headerRows = rowsAbove(layout.headerBottom), footerRow = rowsAbove(layout.footerTop)
        // Keep the sun bright, except when the sky has none to keep or when more contrast was asked for.
        let isFullWidth = layout.textContrast > 5
        let trailing = isFullWidth ? 1 : mix(0.15, 1, max(overcast, fog, scene.snow > 0.1 ? 1 : 0))
        if headerRows > 0 {
            let opacity = inkOpacity(canvas.samples(rows: 0..<headerRows, columns: 0..<(isFullWidth ? width : max(1, width * 6 / 10))))
            let bottom = Float(headerRows)
            canvas.cover(Self.ink) { x, y in
                let side = mix(1, trailing, smoothstep(0.6, 1, x / Float(width)))
                let sunlight = trailing < 1 ? halo(hypotf(x - sun.x, y - sun.y)) : 0
                return opacity * side * (1 - sunlight) * (1 - smoothstep(bottom, bottom + 28 * scale, y))
            }
        }
        if footerRow < height {
            let opacity = inkOpacity(canvas.samples(rows: footerRow..<height, columns: 0..<width))
            let top = Float(footerRow), start = min(mix(horizon, top, 0.4), top - 1)
            canvas.cover(Self.ink) { _, y in opacity * smoothstep(start, top, y) }
        }
    }

    /// The least ink that gives white text its contrast on all but the brightest few percent of the pixels.
    private func inkOpacity(_ darkToBright: [RGB]) -> Float {
        guard !darkToBright.isEmpty else { return 0 }
        let bright = darkToBright[(darkToBright.count - 1) * 97 / 100]
        let limit = 1.05 / Float(layout.textContrast) - 0.05
        return stride(from: Float(0), to: 0.95, by: 0.01).first { relativeLuminance(mix(bright, Self.ink, $0)) <= limit } ?? 0.95
    }
}

/// WCAG relative luminance of an sRGB colour, 0...1.
func relativeLuminance(_ color: SIMD3<Float>) -> Float {
    let linear = [color.x, color.y, color.z].map { value -> Float in
        let share = value / 255
        return share <= 0.03928 ? share / 12.92 : powf((share + 0.055) / 1.055, 2.4)
    }
    return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
}

// MARK: Colours

private struct Palette {
    var zenith: SIMD3<Float>
    var middle: SIMD3<Float>
    var horizon: SIMD3<Float>
    var sun: SIMD3<Float>
    var deep: SIMD3<Float>

    /// Sun altitude and the hex colours of the zenith, the middle of the sky, the horizon, the sun and deep water.
    private static let stops: [(altitude: Float, colors: [UInt32])] = [
        (-18, [0x050A1C, 0x0B1633, 0x1A2A4E, 0x8FA8D8, 0x040A18]),
        (-7, [0x101A45, 0x2E2F66, 0x8C5A7E, 0xE08A7A, 0x0A1030]),
        (-2, [0x1D2A66, 0x64477F, 0xEE7F63, 0xFFAA78, 0x11173A]),
        (4, [0x23478A, 0x8A6896, 0xFFA763, 0xFFE0A8, 0x14234A]),
        (12, [0x1F5C9E, 0x6A94B4, 0xFFCB8A, 0xFFF0C4, 0x0A2C48]),
        (24, [0x1762A8, 0x3E8DC6, 0xC6E2E8, 0xFFF8DC, 0x053552]),
        (46, [0x0B5CB2, 0x2A8AD2, 0xB4E4F2, 0xFFFFFF, 0x04415F])
    ]

    init(_ scene: SkyScene, day: Float, overcast: Float) {
        let altitude = clamp(Float(scene.sunAltitude), -18, 46)
        let upper = Self.stops.firstIndex { $0.altitude >= altitude }.map { max($0, 1) } ?? 1
        let from = Self.stops[upper - 1], to = Self.stops[upper]
        let share = (altitude - from.altitude) / (to.altitude - from.altitude)
        let colors = zip(from.colors, to.colors).map { mix(Self.rgb($0), Self.rgb($1), share) }

        zenith = Self.greyed(colors[0], overcast * 0.82)
        middle = Self.greyed(colors[1], overcast * 0.82)
        horizon = Self.greyed(colors[2], overcast * 0.57)
        sun = colors[3]
        deep = colors[4]
        if scene.snow > 0.1 {
            let amount = mix(0.12, 0.8, day)
            zenith = mix(zenith, SIMD3(126, 146, 168), amount * 0.6)
            middle = mix(middle, SIMD3(160, 176, 192), amount * 0.7)
            horizon = mix(horizon, SIMD3(214, 222, 230), amount * 0.8)
            deep = mix(deep, SIMD3(40, 66, 88), day * 0.7)
        }
        if scene.hasThunder {
            zenith = mix(zenith, SIMD3(26, 28, 52), 0.72)
            middle = mix(middle, SIMD3(58, 60, 92), 0.62)
            horizon = mix(horizon, SIMD3(176, 152, 150), 0.4 * day)
            deep = mix(deep, SIMD3(14, 20, 38), 0.6)
        }
    }

    private static func rgb(_ hex: UInt32) -> SIMD3<Float> {
        SIMD3(Float(hex >> 16), Float(hex >> 8 & 0xFF), Float(hex & 0xFF))
    }

    private static func greyed(_ color: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
        let light = color.x * 0.3 + color.y * 0.59 + color.z * 0.11
        return mix(color, SIMD3(0.93, 1, 1.07) * light, amount)
    }
}

// MARK: Noise

extension SkyPainter {
    /// 0..<1, the same for the same cell and scene.
    private func noiseHash(_ x: Int32, _ y: Int32) -> Float {
        var value = UInt32(bitPattern: x) &* 374_761_393 &+ UInt32(bitPattern: y) &* 668_265_263 &+ scene.seed &* 1_274_126_177
        value = (value ^ value >> 13) &* 1_274_126_177
        return Float((value ^ value >> 16) >> 8) / 16_777_216
    }

    private func noise(_ x: Float, _ y: Float) -> Float {
        let column = x.rounded(.down), row = y.rounded(.down)
        let u = x - column, v = y - row
        let eastward = u * u * (3 - 2 * u), southward = v * v * (3 - 2 * v)
        let i = Int32(column), j = Int32(row)
        return mix(
            mix(noiseHash(i, j), noiseHash(i + 1, j), eastward),
            mix(noiseHash(i, j + 1), noiseHash(i + 1, j + 1), eastward),
            southward
        )
    }

    private func fractalNoise(_ x: Float, _ y: Float, octaves: Int) -> Float {
        var sum: Float = 0, amplitude: Float = 0.5, total: Float = 0
        var x = x, y = y
        for _ in 0..<octaves {
            sum += amplitude * noise(x, y)
            total += amplitude
            amplitude *= 0.5
            x = x * 2.03 + 17
            y = y * 2.03 + 9
        }
        return sum / total
    }
}

private struct SeededRandom {
    var state: UInt32

    /// 0..<1
    mutating func next() -> Float {
        state = (state ^ state >> 15) &* 2_246_822_519 &+ 3_266_489_917
        return Float((state ^ state >> 13) >> 8) / 16_777_216
    }
}

// MARK: Pixels

private struct Canvas {
    let width: Int
    let height: Int
    private var pixels: [SIMD3<Float>]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: SIMD3(), count: width * height)
    }

    subscript(x: Int, y: Int) -> SIMD3<Float> {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    var rgba: [UInt8] {
        var bytes = [UInt8](repeating: 255, count: pixels.count * 4)
        for (index, pixel) in pixels.enumerated() {
            let color = pixel.clamped(lowerBound: SIMD3(), upperBound: SIMD3(repeating: 255)).rounded(.toNearestOrEven)
            bytes[index * 4] = UInt8(color.x)
            bytes[index * 4 + 1] = UInt8(color.y)
            bytes[index * 4 + 2] = UInt8(color.z)
        }
        return bytes
    }

    /// Every fourth pixel both ways, from dark to bright.
    func samples(rows: Range<Int>, columns: Range<Int>) -> [SIMD3<Float>] {
        var samples: [(luminance: Float, color: SIMD3<Float>)] = []
        for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 4) {
            for x in stride(from: columns.lowerBound, to: columns.upperBound, by: 4) {
                samples.append((relativeLuminance(self[x, y]), self[x, y]))
            }
        }
        return samples.sorted { $0.luminance < $1.luminance }.map(\.color)
    }

    mutating func cover(_ color: SIMD3<Float>, opacity: (Float, Float) -> Float) {
        cover(color, from: SIMD2(), to: SIMD2(Float(width), Float(height)), opacity: opacity)
    }

    /// Blends `color` over the pixels between two corners; what falls outside the canvas is skipped.
    private mutating func cover(
        _ color: SIMD3<Float>, from: SIMD2<Float>, to: SIMD2<Float>, opacity: (Float, Float) -> Float
    ) {
        let left = Int(clamp(from.x, 0, Float(width))), right = Int(clamp(to.x + 1, 0, Float(width)))
        let top = Int(clamp(from.y, 0, Float(height))), bottom = Int(clamp(to.y + 1, 0, Float(height)))
        guard left < right, top < bottom else { return }
        for y in top..<bottom {
            for x in left..<right {
                let amount = opacity(Float(x), Float(y))
                if amount > 0 { self[x, y] = mix(self[x, y], color, amount) }
            }
        }
    }

    mutating func glow(at center: SIMD2<Float>, radius: Float, color: SIMD3<Float>, opacity: Float, rows: Range<Int>) {
        cover(
            color,
            from: SIMD2(center.x - radius, max(center.y - radius, Float(rows.lowerBound))),
            to: SIMD2(center.x + radius, min(center.y + radius, Float(rows.upperBound) - 1))
        ) { x, y in
            opacity * max(0, 1 - hypotf(x - center.x, y - center.y) / radius)
        }
    }

    mutating func stroke(_ path: [SIMD2<Float>], width: Float, color: SIMD3<Float>, opacity: Float) {
        let reach = width / 2 + 1
        let xs = path.map(\.x), ys = path.map(\.y)
        cover(
            color,
            from: SIMD2(xs.min() ?? 0, ys.min() ?? 0) - reach,
            to: SIMD2(xs.max() ?? 0, ys.max() ?? 0) + reach
        ) { x, y in
            var distance = Float.infinity
            for (from, to) in zip(path, path.dropFirst()) {
                let along = to - from, point = SIMD2(x, y) - from
                let share = clamp((point * along).sum() / max((along * along).sum(), 0.001))
                let gap = point - along * share
                distance = min(distance, hypotf(gap.x, gap.y))
            }
            return opacity * clamp(width / 2 + 0.5 - distance)
        }
    }

    /// Filled, or only its outline when `lineWidth` is set.
    mutating func ellipse(center: SIMD2<Float>, radii: SIMD2<Float>, lineWidth: Float?, color: SIMD3<Float>, opacity: Float) {
        let reach = radii + (lineWidth ?? 0) + 1
        cover(color, from: center - reach, to: center + reach) { x, y in
            let offset = SIMD2(x, y) - center
            let share = hypotf(offset.x / radii.x, offset.y / radii.y)
            // Distance to the edge along the ray from the center.
            let edge = share > 0.001 ? hypotf(offset.x, offset.y) * (1 - 1 / share) : -min(radii.x, radii.y)
            return opacity * (lineWidth.map { clamp($0 / 2 + 0.5 - abs(edge)) } ?? clamp(0.5 - edge))
        }
    }
}

// MARK: Math

private func clamp(_ value: Float, _ low: Float = 0, _ high: Float = 1) -> Float {
    min(high, max(low, value))
}

private func mix(_ from: Float, _ to: Float, _ share: Float) -> Float {
    from + (to - from) * share
}

private func mix(_ from: SIMD3<Float>, _ to: SIMD3<Float>, _ share: Float) -> SIMD3<Float> {
    from + (to - from) * share
}

private func smoothstep(_ from: Float, _ to: Float, _ value: Float) -> Float {
    let share = clamp((value - from) / (to - from))
    return share * share * (3 - 2 * share)
}
