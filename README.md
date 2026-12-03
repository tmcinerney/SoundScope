<p align="center">
  <img src="docs/hero.svg" alt="SoundScope — Native macOS floating audio visualizer bar and zero-latency AUv2 DAW send plugin" width="100%" />
</p>

<p align="center">
  <a href="https://github.com/tmcinerney/SoundScope/actions/workflows/ci-release.yml"><img src="https://github.com/tmcinerney/SoundScope/actions/workflows/ci-release.yml/badge.svg" alt="Build & Release" /></a>
  <a href="https://github.com/tmcinerney/SoundScope/releases/latest"><img src="https://img.shields.io/github/v/release/tmcinerney/SoundScope?label=Download&color=38bdf8" alt="Latest Release" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-7af29e.svg" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/screenshot-bar.png" alt="SoundScope horizontal bar in Studio Cyan theme showing pitch-locked scope, spectrum with harmonic comb and ghost trace, scrolling spectrogram, and stereo vectorscope" width="100%" />
</p>

Native macOS floating audio visualizer bar + companion **Audio Unit (AUv2)** send plugin built for sound design and mixing in **Ableton Live**, **MPC Desktop**, Logic Pro, and other macOS DAWs.

Stays pinned above your DAW without stealing keyboard or MIDI focus — no more losing your analyzers when switching tracks.

---

## Quick Install (macOS 14.2+, Apple Silicon)
### Homebrew (recommended)
```bash
brew install --cask tmcinerney/tap/soundscope
```
Installs both **`SoundScope.app`** (to `/Applications`) and **`SoundScopeSend.component`** (to `~/Library/Audio/Plug-Ins/Components/`).

### Manual Download

1. Download the latest **`SoundScope-*-macOS.dmg`** from [**GitHub Releases**](https://github.com/tmcinerney/SoundScope/releases/latest).
2. Open the `.dmg` and drag **`SoundScope.app`** into `/Applications`.
3. *(Optional, for per-track DAW metering)* Copy **`SoundScopeSend.component`** into:
   ```
   ~/Library/Audio/Plug-Ins/Components/
   ```
4. **First-launch Gatekeeper note:** CI releases are ad-hoc signed (no paid Apple Developer notarization yet). If macOS warns that the app cannot be verified, clear the quarantine flag once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/SoundScope.app ~/Library/Audio/Plug-Ins/Components/SoundScopeSend.component
   ```
5. Launch **SoundScope**. When prompted, allow **System Audio Recording Only** (*System Settings → Privacy & Security → Screen & System Audio Recording*) to tap system or per-app audio directly.

---

## Using with Ableton Live & MPC

| Setup | How to Connect |
|---|---|
| **Ableton Live / MPC Desktop (per-track or Master)** | Restart your DAW once after copying `SoundScopeSend.component` (macOS caches Audio Units per process). Make sure **Audio Units v2** are enabled, then drop **Plug-Ins → AUv2 → SoundScope → SoundScope Send** onto up to 8 tracks (`Send Channel` 1–8). Pick **`Plugin: Send Ch 1–8`** in SoundScope's dropdown. |
| **System / Any App (zero plugins)** | Select **`System Audio (All Apps)`** or a specific running app (`App: Live`, `App: Spotify`, etc.) via macOS Core Audio Process Tap. |
| **Audio Interface / Standalone MPC Hardware** | Route your interface loopback or standalone MPC output into your Mac and pick **`Input: <Your Interface>`** in SoundScope's dropdown. |
| **Offline Visual Self-Test** | Pick **`Test: A2 Saw 110 Hz (Silent)`** or **`Test: A4 Stereo 440 Hz (Silent)`** to verify pitch-lock, harmonics, spectrogram, and stereo phase without playing audio. |

---

## Meters & Sound Design Tools

| Meter | What It Teaches | Key Features |
|---|---|---|
| **Scope** | Waveforms, saturation/clipping, FM/PWM, kick–sub phase | Low-passed Schmitt trigger with sub-sample interpolation, fundamental pitch-lock + note/Hz readout (`A2 · 110.0 Hz`), noise-gated auto-gain |
| **Spectrum** | Filter slopes, resonance, EQ balance, harmonic structure | 8192-pt Hann `vDSP` FFT with interpolated bass curve, named bands (`SUB · LOW · LO-MID · MID · HI-MID · HIGH · AIR`), peak hold, toggleable **Harmonic Comb** ($f_0 \dots 8f_0$), and **Freeze / Ghost** trace to reverse-engineer references |
| **Spectrogram** | Envelopes, transients, kick pitch drops, filter sweeps | Scrolling real-time waterfall with 256-entry precomputed color LUTs |
| **Stereo** | Unison width, panning, mono compatibility | 45° M/S Lissajous vectorscope, $-1 \dots +1$ phase correlation dot (red below 0 warns of mono cancellation), true dBFS L/R peak bars |

---

## Themes, Docking & Controls

- **5 Color Themes:** `Studio Cyan`, `Phosphor CRT`, `Amber Lab`, `Synthwave`, `Monochrome` (persisted across launches).
- **Double-click any meter** to solo/expand it full-width; double-click again to restore all panels.
- **4-Edge Docking:** Dock **Bottom**, **Top**, **Left**, or **Right** (side-docking switches to a vertical stack and a 2-row compact header automatically; position & size persist).
- **Window & Tray Controls:** Pin **Always on Top** (`📌`), **Minimize to Menu Bar** (`−`), and toggle Show/Hide or Dock from the macOS menu bar waveform icon.

<p align="center">
  <img src="docs/screenshot-themes.png" alt="SoundScope color themes: Phosphor CRT, Amber Lab, Synthwave, and Monochrome" width="100%" />
</p>

<details>
<summary><strong>Side-Docked Vertical Layout (Dock Left / Dock Right)</strong></summary>
<br />
<p align="center">
  <img src="docs/screenshot-sidedock.png" alt="SoundScope side-docked vertical layout in Phosphor CRT theme" width="380" />
</p>
</details>

---

## Architecture

```mermaid
flowchart LR
    DAW["Ableton Live / MPC Desktop"] --> AU["SoundScope Send (AUv2)<br/>0-latency pass-through · Ch 1–8"]
    AU -->|"Lock-free POSIX SHM<br/>(/soundscope_ipc_v1)"| Engine["AudioEngine"]
    Sys["macOS System / Per-App Audio"] -->|"Core Audio Process Tap<br/>(macOS 14.2+)"| Engine
    HW["Audio Interface / Standalone MPC"] -->|"Core Audio Input"| Engine
    Engine --> RB["Lock-Free Stereo RingBuffer"]
    RB --> DSP["AudioAnalyzer (Accelerate / vDSP)<br/>8192-pt FFT · Pitch Lock · Stereo"]
    DSP --> UI["Floating NSPanel (60 fps)<br/>Scope · Spectrum · Spectrogram · Stereo"]
```

---

## Build from Source

Requires **macOS 14.2+** (Apple Silicon) and Xcode Command Line Tools (`swift`, `clang++`). Zero third-party SDK downloads needed.

```bash
# Build & launch standalone app
./build-app.sh release
open build/SoundScope.app

# Build, install, and Apple-validate the AUv2 send plugin
./Plugin/AU/build-plugin.sh
auval -v aufx SScp TMcn

# Run DSP & shared-memory IPC verification suite
swift run -c release SoundScopeVerify

# Package a distributable .dmg (ad-hoc signed by default)
./scripts/package-release.sh 0.2.0

# Optional: Developer ID signed + notarized .dmg
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="notarytool-profile" \
./scripts/package-release.sh 0.2.0
```

---

## License

[MIT](LICENSE)
