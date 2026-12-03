import SwiftUI

struct OscilloscopeView: View {
    let samples: [Float]
    let ghostSamples: [Float]?
    let detectedNote: String?
    let theme: ScopeTheme
    let isSoloed: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            MetalOscilloscopeView(samples: samples, ghostSamples: ghostSamples, theme: theme)

            HStack(spacing: 6) {
                Text(isSoloed ? "SCOPE · SOLO" : "SCOPE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                if let note = detectedNote {
                    Text(note)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.scopeStroke)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 3))
                }
            }
            .padding(6)
        }
        .background(theme.panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSoloed ? theme.scopeStroke.opacity(0.45) : .white.opacity(0.08), lineWidth: 1))
    }
}
