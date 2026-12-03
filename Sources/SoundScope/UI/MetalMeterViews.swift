import AppKit
import Metal
import MetalKit
import SwiftUI

final class MetalMeterContext {
    static let shared = MetalMeterContext()

    let device: MTLDevice?
    let commandQueue: MTLCommandQueue?
    let linePipeline: MTLRenderPipelineState?
    let fillPipeline: MTLRenderPipelineState?

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 pos;
    };

    struct ColorVertexOut {
        float4 position [[position]];
        float4 color;
    };

    vertex ColorVertexOut meter_line_vertex(
        const device float2 *pts [[buffer(0)]],
        constant float4 &color [[buffer(1)]],
        uint vid [[vertex_id]]
    ) {
        ColorVertexOut out;
        out.position = float4(pts[vid], 0.0, 1.0);
        out.color = color;
        return out;
    }

    struct FillVertexIn {
        float2 pos;
        float4 color;
    };

    vertex ColorVertexOut meter_fill_vertex(
        const device FillVertexIn *verts [[buffer(0)]],
        uint vid [[vertex_id]]
    ) {
        ColorVertexOut out;
        out.position = float4(verts[vid].pos, 0.0, 1.0);
        out.color = verts[vid].color;
        return out;
    }

    fragment float4 meter_fragment(ColorVertexOut in [[stage_in]]) {
        return in.color;
    }
    """

    private init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue(),
              let lib = try? dev.makeLibrary(source: Self.shaderSource, options: nil),
              let lineVfn = lib.makeFunction(name: "meter_line_vertex"),
              let fillVfn = lib.makeFunction(name: "meter_fill_vertex"),
              let ffn = lib.makeFunction(name: "meter_fragment") else {
            self.device = nil
            self.commandQueue = nil
            self.linePipeline = nil
            self.fillPipeline = nil
            return
        }

        func makePipeline(vertex: MTLFunction) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertex
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = true
            desc.colorAttachments[0].rgbBlendOperation = .add
            desc.colorAttachments[0].alphaBlendOperation = .add
            desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            desc.colorAttachments[0].sourceAlphaBlendFactor = .one
            desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? dev.makeRenderPipelineState(descriptor: desc)
        }

        self.device = dev
        self.commandQueue = queue
        self.linePipeline = makePipeline(vertex: lineVfn)
        self.fillPipeline = makePipeline(vertex: fillVfn)
    }

    static func rgba(_ color: Color, alpha: Float = 1.0) -> SIMD4<Float> {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        return SIMD4<Float>(
            Float(ns.redComponent),
            Float(ns.greenComponent),
            Float(ns.blueComponent),
            Float(ns.alphaComponent) * alpha
        )
    }
}

struct FillVertex {
    var pos: SIMD2<Float>
    var color: SIMD4<Float>
}

// MARK: - 1. Metal Vectorscope (M/S & XY)

final class MetalVectorscopeRenderer: NSObject, MTKViewDelegate {
    private var points: [(Float, Float)] = []
    private var xyMode: Bool = false
    private var strokeColor = SIMD4<Float>(0.48, 0.95, 0.62, 0.9)
    private var bgColor = MTLClearColor(red: 0.04, green: 0.045, blue: 0.06, alpha: 1.0)
    private var vertexScratch: [SIMD2<Float>] = []
    private var gridCircle: [SIMD2<Float>] = []

    override init() {
        super.init()
        vertexScratch.reserveCapacity(1024)
        gridCircle.reserveCapacity(65)
        for i in 0...64 {
            let a = Float(i) / 64.0 * 2.0 * Float.pi
            gridCircle.append(SIMD2<Float>(cos(a) * 0.86, sin(a) * 0.86))
        }
    }

    func update(points: [(Float, Float)], xyMode: Bool, theme: ScopeTheme, view: MTKView) {
        self.points = points
        self.xyMode = xyMode
        self.strokeColor = MetalMeterContext.rgba(theme.stereoStroke, alpha: 0.92)
        let bg = MetalMeterContext.rgba(theme.panelBackground, alpha: 1.0)
        self.bgColor = MTLClearColor(red: Double(bg.x), green: Double(bg.y), blue: Double(bg.z), alpha: 1.0)
        view.clearColor = self.bgColor
        view.draw()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let ctx = MetalMeterContext.shared
        guard let queue = ctx.commandQueue,
              let pipe = ctx.linePipeline,
              let rpd = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let w = max(1.0, Float(view.drawableSize.width))
        let h = max(1.0, Float(view.drawableSize.height))
        let aspectX: Float = w > h ? (h / w) : 1.0
        let aspectY: Float = h > w ? (w / h) : 1.0

        enc.setRenderPipelineState(pipe)

        // Subtle axes + circle
        var gridColor = SIMD4<Float>(1, 1, 1, 0.10)
        let axes: [SIMD2<Float>] = [
            SIMD2<Float>(0, -0.86 * aspectY), SIMD2<Float>(0, 0.86 * aspectY),
            SIMD2<Float>(-0.86 * aspectX, 0), SIMD2<Float>(0.86 * aspectX, 0)
        ]
        enc.setVertexBytes(axes, length: MemoryLayout<SIMD2<Float>>.stride * axes.count, index: 0)
        enc.setVertexBytes(&gridColor, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 4)

        var circleScaled = gridCircle
        for i in 0..<circleScaled.count {
            circleScaled[i] = SIMD2<Float>(circleScaled[i].x * aspectX, circleScaled[i].y * aspectY)
        }
        var circColor = SIMD4<Float>(1, 1, 1, 0.08)
        enc.setVertexBytes(circleScaled, length: MemoryLayout<SIMD2<Float>>.stride * circleScaled.count, index: 0)
        enc.setVertexBytes(&circColor, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        enc.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: circleScaled.count)

        // Stereo / XY trace
        if points.count > 1 {
            vertexScratch.removeAll(keepingCapacity: true)
            let scale: Float = 0.86
            if xyMode {
                for pt in points {
                    let x = max(-1, min(1, pt.0)) * scale * aspectX
                    let y = max(-1, min(1, pt.1)) * scale * aspectY
                    vertexScratch.append(SIMD2<Float>(x, y))
                }
            } else {
                for pt in points {
                    let side = max(-1, min(1, (pt.1 - pt.0) * 0.70710678))
                    let mid = max(-1, min(1, (pt.0 + pt.1) * 0.70710678))
                    vertexScratch.append(SIMD2<Float>(side * scale * aspectX, mid * scale * aspectY))
                }
            }

            var col = strokeColor
            enc.setVertexBytes(vertexScratch, length: MemoryLayout<SIMD2<Float>>.stride * vertexScratch.count, index: 0)
            enc.setVertexBytes(&col, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
            enc.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: vertexScratch.count)
        }

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

struct MetalVectorscopeView: NSViewRepresentable {
    let points: [(Float, Float)]
    let xyMode: Bool
    let theme: ScopeTheme

    final class Coordinator {
        let renderer = MetalVectorscopeRenderer()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MetalMeterContext.shared.device
        view.delegate = context.coordinator.renderer
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.framebufferOnly = true
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.renderer.update(points: points, xyMode: xyMode, theme: theme, view: nsView)
    }
}

// MARK: - 2. Metal Oscilloscope

final class MetalOscilloscopeRenderer: NSObject, MTKViewDelegate {
    private var samples: [Float] = []
    private var ghost: [Float]? = nil
    private var strokeColor = SIMD4<Float>(0.28, 0.90, 0.96, 1.0)
    private var ghostColor = SIMD4<Float>(1.0, 0.58, 0.0, 0.48)
    private var vertexScratch: [SIMD2<Float>] = []

    override init() {
        super.init()
        vertexScratch.reserveCapacity(256)
    }

    func update(samples: [Float], ghost: [Float]?, theme: ScopeTheme, view: MTKView) {
        self.samples = samples
        self.ghost = ghost
        self.strokeColor = MetalMeterContext.rgba(theme.scopeStroke, alpha: 1.0)
        self.ghostColor = MetalMeterContext.rgba(theme.ghostStroke, alpha: 0.50)
        let bg = MetalMeterContext.rgba(theme.panelBackground, alpha: 1.0)
        view.clearColor = MTLClearColor(red: Double(bg.x), green: Double(bg.y), blue: Double(bg.z), alpha: 1.0)
        view.draw()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let ctx = MetalMeterContext.shared
        guard let queue = ctx.commandQueue,
              let pipe = ctx.linePipeline,
              let rpd = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        enc.setRenderPipelineState(pipe)

        // Zero + ±0.5 guides
        var zeroCol = SIMD4<Float>(1, 1, 1, 0.14)
        let zeroLine: [SIMD2<Float>] = [SIMD2<Float>(-1, 0), SIMD2<Float>(1, 0)]
        enc.setVertexBytes(zeroLine, length: MemoryLayout<SIMD2<Float>>.stride * 2, index: 0)
        enc.setVertexBytes(&zeroCol, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 2)

        var halfCol = SIMD4<Float>(1, 1, 1, 0.06)
        let halfLines: [SIMD2<Float>] = [
            SIMD2<Float>(-1, 0.42), SIMD2<Float>(1, 0.42),
            SIMD2<Float>(-1, -0.42), SIMD2<Float>(1, -0.42)
        ]
        enc.setVertexBytes(halfLines, length: MemoryLayout<SIMD2<Float>>.stride * 4, index: 0)
        enc.setVertexBytes(&halfCol, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: 4)

        func drawWave(_ pts: [Float], color: SIMD4<Float>) {
            guard pts.count > 1 else { return }
            vertexScratch.removeAll(keepingCapacity: true)
            let denom = Float(pts.count - 1)
            for i in 0..<pts.count {
                let x = -1.0 + (Float(i) / denom) * 2.0
                let y = max(-1.0, min(1.0, pts[i])) * 0.84
                vertexScratch.append(SIMD2<Float>(x, y))
            }
            var c = color
            enc.setVertexBytes(vertexScratch, length: MemoryLayout<SIMD2<Float>>.stride * vertexScratch.count, index: 0)
            enc.setVertexBytes(&c, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
            enc.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: vertexScratch.count)
        }

        if let g = ghost {
            drawWave(g, color: ghostColor)
        }
        drawWave(samples, color: strokeColor)

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

struct MetalOscilloscopeView: NSViewRepresentable {
    let samples: [Float]
    let ghostSamples: [Float]?
    let theme: ScopeTheme

    final class Coordinator {
        let renderer = MetalOscilloscopeRenderer()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MetalMeterContext.shared.device
        view.delegate = context.coordinator.renderer
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.framebufferOnly = true
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.renderer.update(samples: samples, ghost: ghostSamples, theme: theme, view: nsView)
    }
}

// MARK: - 3. Metal Spectrum Analyzer

final class MetalSpectrumRenderer: NSObject, MTKViewDelegate {
    private var spectrum: [Float] = []
    private var peakHold: [Float] = []
    private var ghost: [Float]? = nil
    private var detectedHz: Float? = nil
    private var showHarmonics: Bool = true
    private var strokeColor = SIMD4<Float>(0.42, 0.82, 1.0, 1.0)
    private var fillTopColor = SIMD4<Float>(0.42, 0.82, 1.0, 0.38)
    private var fillBotColor = SIMD4<Float>(0.42, 0.82, 1.0, 0.04)
    private var harmonicColor = SIMD4<Float>(1.0, 0.90, 0.25, 0.45)
    private var ghostColor = SIMD4<Float>(1.0, 0.58, 0.0, 0.65)
    private var lineScratch: [SIMD2<Float>] = []
    private var fillScratch: [FillVertex] = []

    private let minFreq: Float = 20.0
    private let maxFreq: Float = 20000.0

    override init() {
        super.init()
        lineScratch.reserveCapacity(256)
        fillScratch.reserveCapacity(512)
    }

    func update(
        spectrum: [Float],
        peakHold: [Float],
        ghost: [Float]?,
        detectedHz: Float?,
        showHarmonics: Bool,
        theme: ScopeTheme,
        view: MTKView
    ) {
        self.spectrum = spectrum
        self.peakHold = peakHold
        self.ghost = ghost
        self.detectedHz = detectedHz
        self.showHarmonics = showHarmonics
        self.strokeColor = MetalMeterContext.rgba(theme.spectrumStroke, alpha: 1.0)
        self.fillTopColor = MetalMeterContext.rgba(theme.spectrumStroke, alpha: 0.38)
        self.fillBotColor = MetalMeterContext.rgba(theme.spectrumStroke, alpha: 0.04)
        self.harmonicColor = MetalMeterContext.rgba(theme.harmonicLine, alpha: 0.40)
        self.ghostColor = MetalMeterContext.rgba(theme.ghostStroke, alpha: 0.65)
        let bg = MetalMeterContext.rgba(theme.panelBackground, alpha: 1.0)
        view.clearColor = MTLClearColor(red: Double(bg.x), green: Double(bg.y), blue: Double(bg.z), alpha: 1.0)
        view.draw()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func freqToNDCX(_ freq: Float) -> Float {
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        let norm = (log10(max(minFreq, min(maxFreq, freq))) - logMin) / (logMax - logMin)
        return -1.0 + norm * 2.0
    }

    func draw(in view: MTKView) {
        let ctx = MetalMeterContext.shared
        guard let queue = ctx.commandQueue,
              let linePipe = ctx.linePipeline,
              let fillPipe = ctx.fillPipeline,
              let rpd = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

        let topNDC: Float = 0.80 // reserve top ~10% for band header labels

        // 1. Live Spectrum Fill (triangle strip)
        if spectrum.count > 1 {
            fillScratch.removeAll(keepingCapacity: true)
            let denom = Float(spectrum.count - 1)
            for i in 0..<spectrum.count {
                let x = -1.0 + (Float(i) / denom) * 2.0
                let v = max(0, min(1, spectrum[i]))
                let y = -1.0 + v * (topNDC + 1.0)
                fillScratch.append(FillVertex(pos: SIMD2<Float>(x, y), color: fillTopColor))
                fillScratch.append(FillVertex(pos: SIMD2<Float>(x, -1.0), color: fillBotColor))
            }
            enc.setRenderPipelineState(fillPipe)
            enc.setVertexBytes(fillScratch, length: MemoryLayout<FillVertex>.stride * fillScratch.count, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: fillScratch.count)
        }

        enc.setRenderPipelineState(linePipe)

        // 2. Band vertical dividers + horizontal dB guides
        var gridCol = SIMD4<Float>(1, 1, 1, 0.07)
        let bandFreqs: [Float] = [60, 250, 500, 2000, 4000, 10000]
        var gridVerts: [SIMD2<Float>] = []
        gridVerts.reserveCapacity(18)
        for f in bandFreqs {
            let x = freqToNDCX(f)
            gridVerts.append(SIMD2<Float>(x, -1.0))
            gridVerts.append(SIMD2<Float>(x, 1.0))
        }
        for frac in [Float(0.28), Float(0.57), Float(0.85)] {
            let y = topNDC - frac * (topNDC + 1.0)
            gridVerts.append(SIMD2<Float>(-1.0, y))
            gridVerts.append(SIMD2<Float>(1.0, y))
        }
        enc.setVertexBytes(gridVerts, length: MemoryLayout<SIMD2<Float>>.stride * gridVerts.count, index: 0)
        enc.setVertexBytes(&gridCol, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
        enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: gridVerts.count)

        // 3. Harmonic Comb (f0..8*f0)
        if showHarmonics, let f0 = detectedHz, f0 >= 25 {
            var hVerts: [SIMD2<Float>] = []
            hVerts.reserveCapacity(16)
            for h in 1...8 {
                let fh = f0 * Float(h)
                guard fh <= maxFreq else { break }
                let x = freqToNDCX(fh)
                hVerts.append(SIMD2<Float>(x, -1.0))
                hVerts.append(SIMD2<Float>(x, topNDC))
            }
            if !hVerts.isEmpty {
                var hc = harmonicColor
                enc.setVertexBytes(hVerts, length: MemoryLayout<SIMD2<Float>>.stride * hVerts.count, index: 0)
                enc.setVertexBytes(&hc, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
                enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: hVerts.count)
            }
        }

        func drawCurve(_ bins: [Float], color: SIMD4<Float>) {
            guard bins.count > 1 else { return }
            lineScratch.removeAll(keepingCapacity: true)
            let denom = Float(bins.count - 1)
            for i in 0..<bins.count {
                let x = -1.0 + (Float(i) / denom) * 2.0
                let v = max(0, min(1, bins[i]))
                let y = -1.0 + v * (topNDC + 1.0)
                lineScratch.append(SIMD2<Float>(x, y))
            }
            var c = color
            enc.setVertexBytes(lineScratch, length: MemoryLayout<SIMD2<Float>>.stride * lineScratch.count, index: 0)
            enc.setVertexBytes(&c, length: MemoryLayout<SIMD4<Float>>.size, index: 1)
            enc.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: lineScratch.count)
        }

        if let g = ghost {
            drawCurve(g, color: ghostColor)
        }
        drawCurve(peakHold, color: SIMD4<Float>(1, 1, 1, 0.28))
        drawCurve(spectrum, color: strokeColor)

        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

struct MetalSpectrumView: NSViewRepresentable {
    let spectrum: [Float]
    let peakHold: [Float]
    let ghostSpectrum: [Float]?
    let detectedHz: Float?
    let showHarmonics: Bool
    let theme: ScopeTheme

    final class Coordinator {
        let renderer = MetalSpectrumRenderer()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MetalMeterContext.shared.device
        view.delegate = context.coordinator.renderer
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.framebufferOnly = true
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.renderer.update(
            spectrum: spectrum,
            peakHold: peakHold,
            ghost: ghostSpectrum,
            detectedHz: detectedHz,
            showHarmonics: showHarmonics,
            theme: theme,
            view: nsView
        )
    }
}
