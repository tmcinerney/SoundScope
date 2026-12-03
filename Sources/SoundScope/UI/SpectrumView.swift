import SwiftUI

struct SpectrumView: View {
    let spectrum: [Float]
    let peakHold: [Float]
    let ghostSpectrum: [Float]?
    let detectedHz: Float?
    let showHarmonics: Bool
    let theme: ScopeTheme
    let isSoloed: Bool

    private let minFreq: Float = 20
    private let maxFreq: Float = 20000

    private let bands: [(label: String, low: Float, high: Float)] = [
        ("SUB", 20, 60),
        ("LOW", 60, 250),
        ("LO-MID", 250, 500),
        ("MID", 500, 2000),
        ("HI-MID", 2000, 4000),
        ("HIGH", 4000, 10000),
        ("AIR", 10000, 20000)
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let topPad: CGFloat = 18
                let plotH = max(1, size.height - topPad)

                for band in bands {
                    let x0 = freqToX(band.low, width: size.width)
                    let x1 = freqToX(band.high, width: size.width)

                    var div = Path()
                    div.move(to: CGPoint(x: x0, y: 0))
                    div.addLine(to: CGPoint(x: x0, y: size.height))
                    ctx.stroke(div, with: .color(.white.opacity(0.08)), lineWidth: 1)

                    let midX = (x0 + x1) * 0.5
                    let text = Text(band.label)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.5))
                    ctx.draw(text, at: CGPoint(x: midX, y: 9), anchor: .center)
                }

                for frac in [0.28, 0.57, 0.85] {
                    let y = topPad + plotH * CGFloat(frac)
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1)
                }

                if showHarmonics, let f0 = detectedHz, f0 >= 25 {
                    for h in 1...8 {
                        let fh = f0 * Float(h)
                        guard fh <= maxFreq else { break }
                        let x = freqToX(fh, width: size.width)
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: topPad))
                        p.addLine(to: CGPoint(x: x, y: size.height))
                        ctx.stroke(
                            p,
                            with: .color(h == 1 ? theme.harmonicLine.opacity(0.60) : theme.harmonicLine.opacity(0.24)),
                            style: StrokeStyle(lineWidth: h == 1 ? 1.2 : 0.8, dash: [3, 3])
                        )
                    }
                }

                if let ghost = ghostSpectrum, ghost.count > 1 {
                    let gPath = curvePath(ghost, width: size.width, topPad: topPad, plotH: plotH)
                    ctx.stroke(gPath, with: .color(theme.ghostStroke.opacity(0.65)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
                }

                if peakHold.count > 1 {
                    let pPath = curvePath(peakHold, width: size.width, topPad: topPad, plotH: plotH)
                    ctx.stroke(pPath, with: .color(.white.opacity(0.28)), lineWidth: 1)
                }

                if spectrum.count > 1 {
                    let linePath = curvePath(spectrum, width: size.width, topPad: topPad, plotH: plotH)
                    var fillPath = linePath
                    fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
                    fillPath.addLine(to: CGPoint(x: 0, y: size.height))
                    fillPath.closeSubpath()

                    ctx.fill(
                        fillPath,
                        with: .linearGradient(
                            Gradient(colors: [theme.spectrumFillTop, theme.spectrumFillBottom]),
                            startPoint: CGPoint(x: 0, y: topPad),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    ctx.stroke(linePath, with: .color(theme.spectrumStroke), lineWidth: 1.6)
                }
            }
        }
        .background(theme.panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSoloed ? theme.spectrumStroke.opacity(0.45) : .white.opacity(0.08), lineWidth: 1))
    }

    private func freqToX(_ freq: Float, width: CGFloat) -> CGFloat {
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)
        let norm = (log10(max(minFreq, min(maxFreq, freq))) - logMin) / (logMax - logMin)
        return CGFloat(norm) * width
    }

    private func curvePath(_ bins: [Float], width: CGFloat, topPad: CGFloat, plotH: CGFloat) -> Path {
        var path = Path()
        let stepX = width / CGFloat(bins.count - 1)
        for i in 0..<bins.count {
            let x = CGFloat(i) * stepX
            let y = topPad + plotH * (1.0 - CGFloat(max(0, min(1, bins[i]))))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
