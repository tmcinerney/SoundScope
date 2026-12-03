# SoundScope

Native macOS floating audio visualizer bar + companion Audio Unit (AUv2) send plugin for sound design and mixing in Ableton Live, MPC Desktop, and other macOS DAWs.

## Features
- **Floating focus-free bar** (`NSPanel`) with menu bar tray icon, Always-on-Top pin, Minimize to Menu Bar, 4-edge Docking (Bottom/Top/Left/Right with automatic vertical layout), and Double-Click Solo per panel.
- **4 Real-Time Meters (vDSP / Accelerate):**
  - **Pitch-Locked Oscilloscope** — low-passed Schmitt trigger, sub-sample interpolation, fundamental pitch + note readout.
  - **Log Spectrum Analyzer** — 8192-pt Hann FFT, `SUB / LOW / LO-MID / MID / HI-MID / HIGH / AIR` band headers, peak hold, harmonic comb ($f_0 \dots 8f_0$), and Freeze / Ghost trace overlay.
  - **Scrolling Spectrogram** — 5 selectable color themes with precomputed palette LUTs.
  - **Stereo Vectorscope + Phase Correlation + L/R Peak Meters**.
- **Audio Sources:**
  - Core Audio Process Tap (`System Audio` or per-app tap, macOS 14.2+).
  - Hardware audio inputs (interfaces, loopback, standalone MPC audio-in).
  - **Companion AUv2 Plugin (`SoundScope Send`)** — zero-latency lock-free POSIX shared memory (`/soundscope_ipc_v1`) with 8 selectable channels (`Ch 1–8`).
  - Built-in silent test oscillators (`A2 Saw 110 Hz`, `A4 Stereo 440 Hz`).

## Build & Install

### Standalone App
```bash
./build-app.sh release
open build/SoundScope.app
```

### Companion AUv2 Plugin (`SoundScope Send`)
```bash
./Plugin/AU/build-plugin.sh
auval -v aufx SScp TMcn
```
Installs to `~/Library/Audio/Plug-Ins/Components/SoundScopeSend.component`. Restart Ableton Live / MPC Desktop after first install, then load **Plug-Ins → AUv2 → SoundScope → SoundScope Send**.

### DSP & IPC Verification
```bash
swift run -c release SoundScopeVerify
```

### Packaging a Distributable `.dmg`
```bash
# Ad-hoc signed DMG
./scripts/package-release.sh 0.2.0

# Developer ID signed + notarized DMG (requires Apple Developer Program cert)
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="notarytool-profile" \
./scripts/package-release.sh 0.2.0
```
