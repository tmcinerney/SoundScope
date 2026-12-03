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
        ZStack(alignment: .top) {
            MetalSpectrumView(
                spectrum: spectrum,
                peakHold: peakHold,
                ghostSpectrum: ghostSpectrum,
                detectedHz: detectedHz,
                showHarmonics: showHarmonics,
                theme: theme
            )

            // Static band headers along the top
            GeometryReader { geo in
                ForEach(bands, id: \.label) { band in
                    let x0 = freqToX(band.low, width: geo.size.width)
                    let x1 = freqToX(band.high, width: geo.size.width)
                    Text(band.label)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .position(x: (x0 + x1) * 0.5, y: 9)
                }
            }
            .allowsHitTesting(false)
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
}
