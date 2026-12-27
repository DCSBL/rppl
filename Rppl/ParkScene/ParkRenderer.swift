import CoreGraphics
import Foundation
import Metal
import RpplCore

/// The pictures the shader reads for one park, ready on the GPU.
nonisolated struct ParkGround: @unchecked Sendable {
    let photo: MTLTexture
    /// Water, height and distance to the shore; see `scripts/park-photos.py`.
    let terrain: MTLTexture
    /// A coarse photo of a wide square around the park; water in its alpha.
    let around: MTLTexture
    /// Nil for drawn land.
    var water: ParkWater?
}

/// Runs `ParkShader`: into a normal image for a card, or straight onto the screen for `ParkMetalView`.
nonisolated final class ParkRenderer: @unchecked Sendable {
    /// Nil without a usable GPU: the scene then stays a plain colour. The first use compiles the shader.
    static let shared = ParkRenderer()

    /// The format the screen takes.
    static let pictureFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let park: MTLRenderPipelineState
    private let blur: MTLRenderPipelineState
    private let lens: MTLRenderPipelineState
    private let strokes: MTLRenderPipelineState
    private let land: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: ParkShader.source + ParkLandShader.source, options: nil)
            func pipeline(
                _ fragment: String, _ format: MTLPixelFormat, vertex: String = "parkVertex", blends: Bool = false
            ) throws -> MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: vertex)
                descriptor.fragmentFunction = library.makeFunction(name: fragment)
                descriptor.colorAttachments[0].pixelFormat = format
                if blends {
                    // The shader has already multiplied its colour by its opacity.
                    descriptor.colorAttachments[0].isBlendingEnabled = true
                    descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                }
                return try device.makeRenderPipelineState(descriptor: descriptor)
            }
            park = try pipeline("parkFragment", .rgba16Float)
            blur = try pipeline("parkBlur", .rgba16Float)
            lens = try pipeline("parkLens", Self.pictureFormat)
            strokes = try pipeline("parkStrokeColor", Self.pictureFormat, vertex: "parkStroke", blends: true)
            land = try pipeline("parkLand", .rgba8Unorm)
        } catch {
            WakeLog.error(.ui, "park shader: \(error.localizedDescription)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    /// A texture of `side` by `side` RGBA pixels, with smaller copies for the far end of the park.
    func texture(_ pixels: [UInt8], side: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        guard pixels.count == side * side * 4,
              let texture = device.makeTexture(descriptor: descriptor),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeBlitCommandEncoder() else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: pixels, bytesPerRow: side * 4)
        encoder.generateMipmaps(for: texture)
        encoder.endEncoding()
        commands.commit()
        return texture
    }

    /// Made-up land around the real cable or lap, in the pictures a photographed park has.
    func ground(for scene: ParkScene) -> ParkGround? {
        guard let commands = queue.makeCommandBuffer() else { return nil }
        let line = scene.waterline.map { SIMD4(Float($0.x), Float($0.y), 0, 0) }
        var random = SeededRandom(seed: scene.landSeed)
        let seed = SIMD4(Float(random.next() * 50), Float(random.next() * 50), 0, 0)
        func picture(_ kind: Float, side: Int, meters: Double) -> MTLTexture? {
            guard let target = canvas(.rgba8Unorm, width: side, height: side, mipmapped: true) else { return nil }
            draw(land, reading: [], uniforms: [SIMD4(Float(side), Float(meters), kind, Float(line.count)), seed] + line, to: target, in: commands)
            guard let blit = commands.makeBlitCommandEncoder() else { return nil }
            blit.generateMipmaps(for: target)
            blit.endEncoding()
            return target
        }
        guard let photo = picture(0, side: 2_048, meters: ParkPhotos.sideMeters),
              let terrain = picture(1, side: 1_024, meters: ParkPhotos.sideMeters),
              let around = picture(2, side: 1_024, meters: ParkPhotos.wideMeters) else { return nil }
        commands.commit()
        return ParkGround(photo: photo, terrain: terrain, around: around)
    }

    /// One moment of a park, everything of it that the GPU needs.
    struct Moment: Sendable {
        let uniforms: [SIMD4<Float>]
        /// `ParkDrawing.corners`
        let corners: [SIMD4<Float>]
    }

    /// The ground alone, before the lens: the costly half, which stays the same while only the lens changes.
    func drawGround(_ ground: ParkGround, uniforms: [SIMD4<Float>], to sharp: MTLTexture, in commands: MTLCommandBuffer) {
        draw(park, reading: [ground.photo, ground.terrain, ground.around], uniforms: uniforms, to: sharp, in: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        blit.generateMipmaps(for: sharp)
        blit.endEncoding()
    }

    /// What the lens puts well out of focus, on a `softCanvas`: again whenever the ground or the tiles moved.
    func drawBlur(of sharp: MTLTexture, uniforms: [SIMD4<Float>], to soft: MTLTexture, in commands: MTLCommandBuffer) {
        draw(blur, reading: [sharp], uniforms: uniforms, to: soft, in: commands)
    }

    /// The ground through the lens, with the park and its weather on it.
    func drawPicture(
        _ moment: Moment, ground sharp: MTLTexture, blur soft: MTLTexture, to target: MTLTexture, in commands: MTLCommandBuffer
    ) {
        draw(lens, reading: [sharp, soft], uniforms: moment.uniforms, to: target, in: commands) { encoder in
            let stride = MemoryLayout<SIMD4<Float>>.stride
            guard !moment.corners.isEmpty,
                  let corners = device.makeBuffer(bytes: moment.corners, length: moment.corners.count * stride) else { return }
            encoder.setRenderPipelineState(strokes)
            encoder.setVertexBuffer(corners, offset: 0, index: 0)
            encoder.setVertexBytes(moment.uniforms, length: moment.uniforms.count * stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: moment.corners.count / 3)
        }
    }

    func groundCanvas(width: Int, height: Int) -> MTLTexture? {
        canvas(.rgba16Float, width: width, height: height, mipmapped: true)
    }

    /// One pixel a point: `points` is the size of the picture.
    func softCanvas(points: SIMD2<Double>) -> MTLTexture? {
        canvas(.rgba16Float, width: max(1, Int(points.x)), height: max(1, Int(points.y)))
    }

    func makeCommands() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    /// Nil when the GPU refused, such as in the background.
    func image(
        _ ground: ParkGround, moment: Moment, points: SIMD2<Double>, ground size: SIMD2<Int>, width: Int, height: Int
    ) async -> CGImage? {
        let bytesPerRow = width * 4
        guard width > 0, height > 0, size.x > 0, size.y > 0,
              let sharp = groundCanvas(width: size.x, height: size.y),
              let soft = softCanvas(points: points),
              let target = canvas(Self.pictureFormat, width: width, height: height),
              let output = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
              let commands = makeCommands() else { return nil }
        drawGround(ground, uniforms: moment.uniforms, to: sharp, in: commands)
        drawBlur(of: sharp, uniforms: moment.uniforms, to: soft, in: commands)
        drawPicture(moment, ground: sharp, blur: soft, to: target, in: commands)
        guard let copy = commands.makeBlitCommandEncoder() else { return nil }
        copy.copy(
            from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: output, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height
        )
        copy.endEncoding()
        let isDone = await withCheckedContinuation { continuation in
            commands.addCompletedHandler { continuation.resume(returning: $0.status == .completed) }
            commands.commit()
        }
        guard isDone,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes: output.contents(), count: output.length) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// Something to draw on, with room for smaller copies when it is read again.
    private func canvas(_ format: MTLPixelFormat, width: Int, height: Int, mipmapped: Bool = false) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: mipmapped
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }

    private func draw(
        _ pipeline: MTLRenderPipelineState, reading textures: [MTLTexture], uniforms: [SIMD4<Float>], to target: MTLTexture,
        in commands: MTLCommandBuffer, then more: (MTLRenderCommandEncoder) -> Void = { _ in }
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(uniforms, length: uniforms.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        more(encoder)
        encoder.endEncoding()
    }
}
