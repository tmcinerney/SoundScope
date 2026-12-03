<p align="center">
  <img src="docs/hero.svg" alt="SoundScope — Native macOS floating audio visualizer bar and zero-latency AUv2 DAW send plugin" width="100%" />
</p>

<p align="center">
  <a href="https://github.com/tmcinerney/SoundScope/actions/workflows/ci-release.yml"><img src="https://github.com/tmcinerney/SoundScope/actions/workflows/ci-release.yml/badge.svg" alt="Build & Release" /></a>
  <a href="https://github.com/tmcinerney/SoundScope/releases"><img src="https://img.shields.io/github/v/release/tmcinerney/SoundScope?label=Download&color=38bdf8" alt="Latest Release" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-7af29e.svg" alt="MIT License" /></a>
</p>

<p align="center">
  <img src="docs/screenshot-bar.png" alt="SoundScope horizontal bar in Studio Cyan theme showing pitch-locked scope, gFractor-style spectrum with harmonic comb and ghost trace, scrolling spectrogram, and stereo vectorscope" width="100%" />
</p>

Native macOS floating audio visualizer bar + companion **Audio Unit (AUv2)** send plugin built for sound design and mixing in **Ableton Live**, **MPC Desktop**, and other macOS DAWs.

Stays pinned above your DAW without stealing keyboard or MIDI focus — no more losing your analyzers when switching tracks.

---

## Meters & Sound Design Tools

| Meter | What It Shows | Highlights |
|---|---|---|
| **Scope** | Raw waveform shape over time | Low-passed Schmitt trigger with sub-sample interpolation, fundamental pitch-lock + live note/Hz badge (`A2 · 110.0 Hz`), noise-gated auto-gain |
| **Spectrum** | Frequency energy (`20 Hz – 20 kHz`) | 8192-pt Hann `vDSP` FFT with interpolated bass curve, named bands (`SUB · LOW · LO-MID · MID · HI-MID · HIGH · AIR`), peak hold, toggleable **Harmonic Comb** ($f_0 \dots 8f_0$), and **Freeze / Ghost** reference trace |
| **Spectrogram** | Frequency energy over time | Real-time scrolling waterfall with 256-entry precomputed color LUTs for envelopes, kick pitch drops, filter sweeps, and reverb tails |
| **Stereo** | Width, panning, and phase | 45° M/S Lissajous vectorscope, $-1 \dots +1$ phase correlation indicator, and true dBFS L/R peak meters |

---

## Themes & Docking

Switch between **5 built-in themes** (`Studio Cyan`, `Phosphor CRT`, `Amber Lab`, `Synthwave`, `Monochrome`), **double-click any meter** to solo/expand it full-width, pin **Always on Top**, minimize to the **macOS menu bar tray**, or dock to any screen edge (**Bottom, Top, Left, Right**).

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

## Download or Build

Download the latest `.dmg` (contains both `SoundScope.app` and `SoundScopeSend.component`) from [**GitHub Releases**](https://github.com/tmcinerney/SoundScope/releases), or build from source below.

Requires **macOS 14.2+** (Apple Silicon) and Xcode Command Line Tools (`swift`, `clang++`).

### 1. Standalone App (`SoundScope.app`)
```bash
./build-app.sh release
open build/SoundScope.app
```
On first launch, grant **System Audio Recording Only** in *System Settings → Privacy & Security → Screen & System Audio Recording* to tap system or per-app audio directly.

### 2. Companion AUv2 Plugin (`SoundScope Send`)
```bash
./Plugin/AU/build-plugin.sh
auval -v aufx SScp TMcn
```
Installs `SoundScopeSend.component` to `~/Library/Audio/Plug-Ins/Components/` and validates with Apple `auval`.

**Using in Ableton Live / MPC Desktop:**
1. Restart Live / MPC Desktop once after first install (macOS caches the AU registry per process).
2. Load **Plug-Ins → AUv2 → SoundScope → SoundScope Send** on any track or Master.
3. Set **`Send Channel`** (`1–8`) right in the device bar.
4. Select **`Plugin: Send Ch 1`** (matching channel) in SoundScope's dropdown.

### 3. DSP & IPC Verification Suite
```bash
swift run -c release SoundScopeVerify
```
Verifies pitch accuracy (`A4 440 Hz`, `A2 110 Hz`, `E4 329.6 Hz`), spectrum peaks, sawtooth harmonics, mono & inverted-phase correlation, silence gating, freeze/ghost capture, and bit-exact shared-memory IPC round-trips.

### 4. Packaging a Distributable `.dmg`
```bash
# Ad-hoc signed DMG
./scripts/package-release.sh 0.2.0

# Developer ID signed + notarized DMG (requires Apple Developer Program cert)
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="notarytool-profile" \
./scripts/package-release.sh 0.2.0
```

---

## License

[MIT](LICENSE)
