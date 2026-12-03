import SwiftUI

struct VectorscopeView: View {
    let points: [(Float, Float)]
    let correlation: Float
    let peakLeftDB: Float
    let peakRightDB: Float
    let lufsMomentary: Float
    let lufsShortTerm: Float
    let theme: ScopeTheme
    let isSoloed: Bool
    let xyMode: Bool
    let onToggleXY: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            VStack(spacing: 3) {
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, size in
                        let cx = size.width * 0.5
                        let cy = size.height * 0.5
                        let r = min(cx, cy) * 0.86

                        var axes = Path()
                        axes.move(to: CGPoint(x: cx, y: cy - r))
                        axes.addLine(to: CGPoint(x: cx, y: cy + r))
                        axes.move(to: CGPoint(x: cx - r, y: cy))
                        axes.addLine(to: CGPoint(x: cx + r, y: cy))
                        ctx.stroke(axes, with: .color(.white.opacity(0.10)), lineWidth: 1)

                        let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                        ctx.stroke(circle, with: .color(.white.opacity(0.08)), lineWidth: 1)

                        var trace = Path()
                        for (idx, pt) in points.enumerated() {
                            let px: CGFloat
                            let py: CGFloat
                            if xyMode {
                                px = CGFloat(pt.0)
                                py = CGFloat(pt.1)
                            } else {
                                px = CGFloat((pt.1 - pt.0) * 0.707)
                                py = CGFloat((pt.0 + pt.1) * 0.707)
                            }
                            let x = cx + max(-1, min(1, px)) * r
                            let y = cy - max(-1, min(1, py)) * r
                            if idx == 0 {
                                trace.move(to: CGPoint(x: x, y: y))
                            } else {
                                trace.addLine(to: CGPoint(x: x, y: y))
                            }
                        }
                        // Phosphor bloom + crisp core
                        ctx.stroke(trace, with: .color(theme.stereoStroke.opacity(0.24)), lineWidth: 3.2)
                        ctx.stroke(trace, with: .color(theme.stereoStroke.opacity(0.90)), lineWidth: 1.15)
                    }

                    HStack {
                        Text(isSoloed ? (xyMode ? "XY · SOLO" : "STEREO · SOLO") : (xyMode ? "XY" : "STEREO"))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.55))
                        Spacer()
                        Button(action: onToggleXY) {
                            Text(xyMode ? "XY" : "M/S")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(xyMode ? theme.stereoStroke.opacity(0.28) : .white.opacity(0.08), in: RoundedRectangle(cornerRadius: 3))
                                .foregroundStyle(xyMode ? theme.stereoStroke : .white.opacity(0.65))
                        }
                        .buttonStyle(.plain)
                        .help("Toggle M/S Mixing Vectorscope vs Raw XY Oscilloscope Mode")
                    }
                    .padding(5)
                }

                // Compact Momentary & Short-Term LUFS readout
                HStack(spacing: 6) {
                    Text(lufsMomentary <= -69.5 ? "M -∞" : String(format: "M %.1f", lufsMomentary))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(lufsShortTerm <= -69.5 ? "S -∞" : String(format: "S %.1f", lufsShortTerm))
                        .foregroundStyle(theme.stereoStroke.opacity(0.9))
                }
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)

                // Phase correlation bar (-1..+1)
                GeometryReader { geo in
                    let w = geo.size.width
                    let norm = CGFloat((correlation + 1.0) * 0.5)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.10))
                        Rectangle()
                            .fill(.white.opacity(0.25))
                            .frame(width: 1)
                            .offset(x: w * 0.5)
                        Circle()
                            .fill(correlation < 0 ? Color.red : theme.stereoStroke)
                            .frame(width: 7, height: 7)
                            .offset(x: max(0, min(w - 7, norm * (w - 7))))
                    }
                }
                .frame(height: 8)
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
            }

            HStack(spacing: 3) {
                PeakBar(db: peakLeftDB, normalColor: theme.stereoStroke)
                PeakBar(db: peakRightDB, normalColor: theme.stereoStroke)
            }
            .padding(.vertical, 6)
            .padding(.trailing, 6)
        }
        .background(theme.panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isSoloed ? theme.stereoStroke.opacity(0.45) : .white.opacity(0.08), lineWidth: 1))
    }
}

private struct PeakBar: View {
    let db: Float
    let normalColor: Color

    var body: some View {
        GeometryReader { geo in
            let norm = CGFloat(max(0, min(1, (db + 60.0) / 60.0)))
            let h = geo.size.height * norm
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 2)
                    .fill(db > -1.0 ? Color.red : (db > -6.0 ? Color.yellow : normalColor))
                    .frame(height: h)
            }
        }
        .frame(width: 6)
    }
}
