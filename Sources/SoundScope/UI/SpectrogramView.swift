import SwiftUI

struct SpectrogramView: View {
    let column: [UInt8]
    let image: CGImage?
    let theme: ScopeTheme
    let isSoloed: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if !column.isEmpty && image == nil {
                MetalSpectrogramView(column: column)
            } else if let img = image {
                Image(decorative: img, scale: 1.0)
                    .resizable()
                    .interpolation(.medium)
            } else {
                theme.panelBackground
            }

            Text(isSoloed ? "SPECTROGRAM · SOLO" : "SPECTROGRAM")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3))
                .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSoloed ? theme.spectrumStroke.opacity(0.45) : .white.opacity(0.08), lineWidth: 1))
    }
}
