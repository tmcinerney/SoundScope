import SwiftUI

struct OscilloscopeView: View {
    let samples: [Float]
    let ghostSamples: [Float]?
    let detectedNote: String?
    let theme: ScopeTheme
    let isSoloed: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, size in
                let midY = size.height * 0.5
                let amp = size.height * 0.42

                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: midY))
                grid.addLine(to: CGPoint(x: size.width, y: midY))
                ctx.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 1)

                var halfGrid = Path()
                halfGrid.move(to: CGPoint(x: 0, y: midY - amp * 0.5))
                halfGrid.addLine(to: CGPoint(x: size.width, y: midY - amp * 0.5))
                halfGrid.move(to: CGPoint(x: 0, y: midY + amp * 0.5))
                halfGrid.addLine(to: CGPoint(x: size.width, y: midY + amp * 0.5))
                ctx.stroke(halfGrid, with: .color(.white.opacity(0.06)), lineWidth: 1)

                if let ghost = ghostSamples, ghost.count > 1 {
                    let gPath = waveformPath(ghost, size: size, midY: midY, amp: amp)
                    ctx.stroke(gPath, with: .color(theme.ghostStroke.opacity(0.5)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                }

                if samples.count > 1 {
                    let path = waveformPath(samples, size: size, midY: midY, amp: amp)
                    ctx.stroke(path, with: .color(theme.scopeStroke), lineWidth: 1.75)
                }
            }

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

    private func waveformPath(_ pts: [Float], size: CGSize, midY: CGFloat, amp: CGFloat) -> Path {
        var path = Path()
        let stepX = size.width / CGFloat(pts.count - 1)
        for i in 0..<pts.count {
            let x = CGFloat(i) * stepX
            let y = midY - CGFloat(max(-1.1, min(1.1, pts[i]))) * amp
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}
