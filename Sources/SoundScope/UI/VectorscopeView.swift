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
                    MetalVectorscopeView(points: points, xyMode: xyMode, theme: theme)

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
