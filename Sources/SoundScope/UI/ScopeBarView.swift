import SoundScopeDSP
import SwiftUI

enum DockEdge: String, CaseIterable {
    case bottom = "Dock Bottom"
    case top = "Dock Top"
    case left = "Dock Left"
    case right = "Dock Right"
}

enum PanelKind: Equatable {
    case scope
    case spectrum
    case spectrogram
    case stereo
}

final class ScopeUIState: ObservableObject {
    @Published var isFrozen = false
    @Published var showHarmonics = true
    @Published var showScope = true
    @Published var showSpectrum = true
    @Published var showSpectrogram = true
    @Published var showStereo = true
    @Published var soloPanel: PanelKind? = nil
    @Published var isCollapsed = false
    @Published var alwaysOnTop: Bool {
        didSet { UserDefaults.standard.set(alwaysOnTop, forKey: "SoundScope.alwaysOnTop") }
    }
    @Published var theme: ScopeTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "SoundScope.theme") }
    }

    init() {
        if UserDefaults.standard.object(forKey: "SoundScope.alwaysOnTop") != nil {
            self.alwaysOnTop = UserDefaults.standard.bool(forKey: "SoundScope.alwaysOnTop")
        } else {
            self.alwaysOnTop = true
        }
        if let saved = UserDefaults.standard.string(forKey: "SoundScope.theme"),
           let t = ScopeTheme(rawValue: saved) {
            self.theme = t
        } else {
            self.theme = .studioCyan
        }
    }

    func toggleSolo(_ panel: PanelKind) {
        soloPanel = (soloPanel == panel) ? nil : panel
    }
}

struct ScopeBarView: View {
    @ObservedObject var audioEngine: AudioEngine
    let analyzer: AudioAnalyzer
    let onDock: (DockEdge) -> Void
    let onToggleAlwaysOnTop: (Bool) -> Void
    let onToggleCollapse: (Bool) -> Void
    let onHide: () -> Void
    let onQuit: () -> Void

    @ObservedObject var uiState: ScopeUIState

    var body: some View {
        VStack(spacing: uiState.isCollapsed ? 0 : 6) {
            // Compact top control bar
            HStack(spacing: 7) {
                Text("SOUNDSCOPE")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))

                Picker("", selection: Binding(
                    get: { audioEngine.selectedSource },
                    set: { audioEngine.start(source: $0) }
                )) {
                    ForEach(audioEngine.availableSources) { src in
                        Text(src.displayName).tag(src)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 215)
                .controlSize(.small)

                Button(action: { audioEngine.refreshSources() }) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh audio sources & running apps")

                Text(audioEngine.statusText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(audioEngine.isRunning ? uiState.theme.stereoStroke : .orange)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !uiState.isCollapsed {
                    ToggleButton(title: uiState.isFrozen ? "Ghost: ON" : "Freeze", isOn: uiState.isFrozen, tint: .orange) {
                        uiState.isFrozen = analyzer.toggleFreeze()
                    }
                    ToggleButton(title: "Harm", isOn: uiState.showHarmonics, tint: .yellow) {
                        uiState.showHarmonics.toggle()
                    }

                    Divider().frame(height: 12)

                    ToggleButton(title: "Scope", isOn: isPanelActive(.scope), tint: .cyan) {
                        togglePanel(.scope)
                    }
                    ToggleButton(title: "Spec", isOn: isPanelActive(.spectrum), tint: .blue) {
                        togglePanel(.spectrum)
                    }
                    ToggleButton(title: "Fall", isOn: isPanelActive(.spectrogram), tint: .purple) {
                        togglePanel(.spectrogram)
                    }
                    ToggleButton(title: "Stereo", isOn: isPanelActive(.stereo), tint: .green) {
                        togglePanel(.stereo)
                    }

                    Divider().frame(height: 12)
                }

                // Theme menu
                Menu {
                    ForEach(ScopeTheme.allCases) { theme in
                        Button {
                            uiState.theme = theme
                            analyzer.palette = theme.palette
                        } label: {
                            HStack {
                                Text(theme.rawValue)
                                if uiState.theme == theme {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "paintpalette")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Color Theme (\(uiState.theme.rawValue))")

                // 4-edge Docking menu
                Menu {
                    Button("Dock Bottom") { onDock(.bottom) }
                    Button("Dock Top") { onDock(.top) }
                    Button("Dock Left") { onDock(.left) }
                    Button("Dock Right") { onDock(.right) }
                } label: {
                    Image(systemName: "rectangle.inset.bottomleading.filled")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Dock to Screen Edge")

                // Always on Top toggle
                Button(action: {
                    uiState.alwaysOnTop.toggle()
                    onToggleAlwaysOnTop(uiState.alwaysOnTop)
                }) {
                    Image(systemName: uiState.alwaysOnTop ? "pin.fill" : "pin.slash")
                        .foregroundStyle(uiState.alwaysOnTop ? uiState.theme.scopeStroke : .white.opacity(0.45))
                }
                .buttonStyle(.borderless)
                .help(uiState.alwaysOnTop ? "Always on Top: ON" : "Always on Top: OFF")

                // Collapse / Expand bar
                Button(action: {
                    uiState.isCollapsed.toggle()
                    onToggleCollapse(uiState.isCollapsed)
                }) {
                    Image(systemName: uiState.isCollapsed ? "chevron.up.circle" : "chevron.down.circle")
                }
                .buttonStyle(.borderless)
                .help(uiState.isCollapsed ? "Expand Meters" : "Collapse to Slim Bar")

                // Minimize / Hide to menu bar
                Button(action: onHide) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("Hide to Menu Bar")

                // Quit
                Button(action: onQuit) {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help("Quit SoundScope")
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, uiState.isCollapsed ? 6 : 0)

            // 60fps visualization strip (hidden when collapsed)
            if !uiState.isCollapsed {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { _ in
                    let snap = analyzer.process(
                        ringBuffer: audioEngine.ringBuffer,
                        sampleRate: audioEngine.sampleRate
                    )
                    GeometryReader { geo in
                        let isVertical = geo.size.height > geo.size.width * 1.15
                        let showSc = shouldDisplay(.scope)
                        let showSp = shouldDisplay(.spectrum)
                        let showFa = shouldDisplay(.spectrogram)
                        let showSt = shouldDisplay(.stereo)
                        let spacing: CGFloat = 6
                        let activeCount = [showSc, showSp, showFa, showSt].filter { $0 }.count
                        let totalSpacing = CGFloat(max(0, activeCount - 1)) * spacing

                        let wScope: CGFloat = showSc ? 1.05 : 0
                        let wSpec: CGFloat = showSp ? 1.90 : 0
                        let wFall: CGFloat = showFa ? 1.05 : 0
                        let wStereo: CGFloat = showSt ? 0.68 : 0
                        let sumW = max(0.01, wScope + wSpec + wFall + wStereo)

                        if isVertical {
                            let usableH = max(1, geo.size.height - totalSpacing)
                            VStack(spacing: spacing) {
                                if showSc {
                                    scopePanel(snap).frame(height: usableH * (wScope / sumW))
                                }
                                if showSp {
                                    spectrumPanel(snap).frame(height: usableH * (wSpec / sumW))
                                }
                                if showFa {
                                    spectrogramPanel(snap).frame(height: usableH * (wFall / sumW))
                                }
                                if showSt {
                                    stereoPanel(snap).frame(height: usableH * (wStereo / sumW))
                                }
                            }
                        } else {
                            let usableW = max(1, geo.size.width - totalSpacing)
                            HStack(spacing: spacing) {
                                if showSc {
                                    scopePanel(snap).frame(width: usableW * (wScope / sumW))
                                }
                                if showSp {
                                    spectrumPanel(snap).frame(width: usableW * (wSpec / sumW))
                                }
                                if showFa {
                                    spectrogramPanel(snap).frame(width: usableW * (wFall / sumW))
                                }
                                if showSt {
                                    stereoPanel(snap).frame(width: usableW * (wStereo / sumW))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func shouldDisplay(_ panel: PanelKind) -> Bool {
        if let solo = uiState.soloPanel {
            return solo == panel
        }
        switch panel {
        case .scope: return uiState.showScope
        case .spectrum: return uiState.showSpectrum
        case .spectrogram: return uiState.showSpectrogram
        case .stereo: return uiState.showStereo
        }
    }

    private func isPanelActive(_ panel: PanelKind) -> Bool {
        if let solo = uiState.soloPanel {
            return solo == panel
        }
        return shouldDisplay(panel)
    }

    private func togglePanel(_ panel: PanelKind) {
        if uiState.soloPanel != nil {
            uiState.soloPanel = nil
            return
        }
        switch panel {
        case .scope: uiState.showScope.toggle()
        case .spectrum: uiState.showSpectrum.toggle()
        case .spectrogram: uiState.showSpectrogram.toggle()
        case .stereo: uiState.showStereo.toggle()
        }
    }

    private func scopePanel(_ snap: AnalyzerSnapshot) -> some View {
        OscilloscopeView(
            samples: snap.scopeSamples,
            ghostSamples: snap.ghostScope,
            detectedNote: snap.detectedNote,
            theme: uiState.theme,
            isSoloed: uiState.soloPanel == .scope
        )
        .onTapGesture(count: 2) { uiState.toggleSolo(.scope) }
    }

    private func spectrumPanel(_ snap: AnalyzerSnapshot) -> some View {
        SpectrumView(
            spectrum: snap.spectrum,
            peakHold: snap.peakHold,
            ghostSpectrum: snap.ghostSpectrum,
            detectedHz: snap.detectedHz,
            showHarmonics: uiState.showHarmonics,
            theme: uiState.theme,
            isSoloed: uiState.soloPanel == .spectrum
        )
        .onTapGesture(count: 2) { uiState.toggleSolo(.spectrum) }
    }

    private func spectrogramPanel(_ snap: AnalyzerSnapshot) -> some View {
        SpectrogramView(
            image: snap.spectrogramImage,
            theme: uiState.theme,
            isSoloed: uiState.soloPanel == .spectrogram
        )
        .onTapGesture(count: 2) { uiState.toggleSolo(.spectrogram) }
    }

    private func stereoPanel(_ snap: AnalyzerSnapshot) -> some View {
        VectorscopeView(
            points: snap.vectorPoints,
            correlation: snap.correlation,
            peakLeftDB: snap.peakLeftDB,
            peakRightDB: snap.peakRightDB,
            theme: uiState.theme,
            isSoloed: uiState.soloPanel == .stereo
        )
        .onTapGesture(count: 2) { uiState.toggleSolo(.stereo) }
    }
}

private struct ToggleButton: View {
    let title: String
    let isOn: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(isOn ? tint.opacity(0.25) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(isOn ? tint.opacity(0.7) : .clear, lineWidth: 1))
                .foregroundStyle(isOn ? .white : .white.opacity(0.5))
        }
        .buttonStyle(.plain)
    }
}
