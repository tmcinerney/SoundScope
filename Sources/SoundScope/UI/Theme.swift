import SoundScopeDSP
import SwiftUI

enum ScopeTheme: String, CaseIterable, Identifiable {
    case studioCyan = "Studio Cyan"
    case phosphorCRT = "Phosphor CRT"
    case amberLab = "Amber Lab"
    case synthwave = "Synthwave"
    case monochrome = "Monochrome"

    var id: String { rawValue }

    var scopeStroke: Color {
        switch self {
        case .studioCyan: return Color(red: 0.28, green: 0.90, blue: 0.96)
        case .phosphorCRT: return Color(red: 0.25, green: 0.98, blue: 0.45)
        case .amberLab: return Color(red: 1.0, green: 0.72, blue: 0.20)
        case .synthwave: return Color(red: 0.98, green: 0.35, blue: 0.85)
        case .monochrome: return Color(white: 0.92)
        }
    }

    var spectrumStroke: Color {
        switch self {
        case .studioCyan: return Color(red: 0.42, green: 0.82, blue: 1.0)
        case .phosphorCRT: return Color(red: 0.30, green: 0.96, blue: 0.48)
        case .amberLab: return Color(red: 1.0, green: 0.68, blue: 0.18)
        case .synthwave: return Color(red: 0.35, green: 0.88, blue: 1.0)
        case .monochrome: return Color(white: 0.88)
        }
    }

    var spectrumFillTop: Color {
        spectrumStroke.opacity(0.38)
    }

    var spectrumFillBottom: Color {
        spectrumStroke.opacity(0.04)
    }

    var stereoStroke: Color {
        switch self {
        case .studioCyan: return Color(red: 0.48, green: 0.95, blue: 0.62)
        case .phosphorCRT: return Color(red: 0.35, green: 1.0, blue: 0.50)
        case .amberLab: return Color(red: 1.0, green: 0.75, blue: 0.25)
        case .synthwave: return Color(red: 0.85, green: 0.42, blue: 1.0)
        case .monochrome: return Color(white: 0.85)
        }
    }

    var harmonicLine: Color {
        switch self {
        case .studioCyan: return .yellow
        case .phosphorCRT: return Color(red: 0.75, green: 1.0, blue: 0.45)
        case .amberLab: return Color(red: 1.0, green: 0.92, blue: 0.55)
        case .synthwave: return Color(red: 1.0, green: 0.85, blue: 0.30)
        case .monochrome: return .white
        }
    }

    var ghostStroke: Color {
        switch self {
        case .amberLab: return .cyan
        default: return .orange
        }
    }

    var panelBackground: Color {
        switch self {
        case .studioCyan: return Color(red: 0.04, green: 0.045, blue: 0.06)
        case .phosphorCRT: return Color(red: 0.025, green: 0.055, blue: 0.035)
        case .amberLab: return Color(red: 0.06, green: 0.042, blue: 0.022)
        case .synthwave: return Color(red: 0.055, green: 0.03, blue: 0.075)
        case .monochrome: return Color(white: 0.05)
        }
    }

    var palette: SpectrogramPalette {
        switch self {
        case .studioCyan: return .magma
        case .phosphorCRT: return .phosphor
        case .amberLab: return .amber
        case .synthwave: return .synthwave
        case .monochrome: return .mono
        }
    }
}
