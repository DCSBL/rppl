import CoreGraphics
import Metal
import RpplCore

/// The two pictures the shader reads for one park, ready on the GPU.
nonisolated struct ParkGround: @unchecked Sendable {
    let photo: MTLTexture
    /// Water, height and distance to the shore; see `scripts/park-photos.py`.
    let terrain: MTLTexture
}

/// Runs `ParkShader` and hands back a normal image, so SwiftUI can cache, fade and blur it.
nonisolated final class ParkRenderer: @unchecked Sendable {
    /// Nil without a usable GPU: the scene then stays a plain colour. The first use compiles the shader.
    static let shared = ParkRenderer()

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let library = try device.makeLibrary(source: ParkShader.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "parkVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "parkFragment")
            descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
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

    /// Nil when the GPU refused, such as in the background.
    func image(_ ground: ParkGround, uniforms: [SIMD4<Float>], width: Int, height: Int) async -> CGImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .private
        let pass = MTLRenderPassDescriptor()
        let bytesPerRow = width * 4
        guard width > 0, height > 0,
              let target = device.makeTexture(descriptor: descriptor),
              let output = device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared),
              let commands = queue.makeCommandBuffer() else { return nil }
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let draw = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        draw.setRenderPipelineState(pipeline)
        draw.setFragmentBytes(uniforms, length: uniforms.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
        draw.setFragmentTexture(ground.photo, index: 0)
        draw.setFragmentTexture(ground.terrain, index: 1)
        draw.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        draw.endEncoding()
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
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
