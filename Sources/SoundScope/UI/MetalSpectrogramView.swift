import Metal
import MetalKit
import SwiftUI

final class MetalSpectrogramRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let texture: MTLTexture
    private let texWidth = 256
    private let texHeight = 128
    private var writeX: Int = 0

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut spec_vertex(uint vid [[vertex_id]]) {
        float2 pos[4] = {
            float2(-1.0, -1.0),
            float2( 1.0, -1.0),
            float2(-1.0,  1.0),
            float2( 1.0,  1.0)
        };
        float2 uv[4] = {
            float2(0.0, 1.0),
            float2(1.0, 1.0),
            float2(0.0, 0.0),
            float2(1.0, 0.0)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = uv[vid];
        return out;
    }

    fragment float4 spec_fragment(
        VertexOut in [[stage_in]],
        texture2d<float> ringTex [[texture(0)]],
        constant float &scrollOffset [[buffer(0)]]
    ) {
        constexpr sampler s(address::repeat, filter::linear);
        float2 coord = float2(fract(in.uv.x + scrollOffset), in.uv.y);
        return ringTex.sample(s, coord);
    }
    """

    init?(mtkView: MTKView) {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let library = try? dev.makeLibrary(source: Self.shaderSource, options: nil),
              let vfn = library.makeFunction(name: "spec_vertex"),
              let ffn = library.makeFunction(name: "spec_fragment") else {
            return nil
        }

        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vfn
        desc.fragmentFunction = ffn
        desc.colorAttachments[0].pixelFormat = mtkView.colorPixelFormat

        guard let pipeline = try? dev.makeRenderPipelineState(descriptor: desc) else {
            return nil
        }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: texWidth,
            height: texHeight,
            mipmapped: false
        )
        texDesc.usage = [.shaderRead]
        guard let tex = dev.makeTexture(descriptor: texDesc) else {
            return nil
        }

        // Initialize texture to dark background
        let w = texWidth
        let h = texHeight
        var initBytes = [UInt8](repeating: 0, count: w * h * 4)
        for i in stride(from: 3, to: initBytes.count, by: 4) { initBytes[i] = 255 }
        initBytes.withUnsafeBytes { raw in
            tex.replace(
                region: MTLRegionMake2D(0, 0, w, h),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: w * 4
            )
        }

        self.device = dev
        self.commandQueue = queue
        self.pipelineState = pipeline
        self.texture = tex
        super.init()

        mtkView.device = dev
        mtkView.delegate = self
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = false
        mtkView.framebufferOnly = true
        mtkView.clearColor = MTLClearColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1.0)
    }

    func pushColumn(_ column: [UInt8], into view: MTKView) {
        guard column.count == texHeight * 4 else { return }
        column.withUnsafeBytes { raw in
            texture.replace(
                region: MTLRegionMake2D(writeX, 0, 1, texHeight),
                mipmapLevel: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: 4
            )
        }
        writeX = (writeX + 1) % texWidth
        view.draw()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let rpd = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = commandQueue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        var offset = Float(writeX) / Float(texWidth)
        enc.setRenderPipelineState(pipelineState)
        enc.setFragmentTexture(texture, index: 0)
        enc.setFragmentBytes(&offset, length: MemoryLayout<Float>.size, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()

        cmd.present(drawable)
        cmd.commit()
    }
}

struct MetalSpectrogramView: NSViewRepresentable {
    let column: [UInt8]

    final class Coordinator {
        var renderer: MetalSpectrogramRenderer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        context.coordinator.renderer = MetalSpectrogramRenderer(mtkView: view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.renderer?.pushColumn(column, into: nsView)
    }
}
