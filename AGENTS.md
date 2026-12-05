# SoundScope Agent Guide

Native macOS (14.2+, Apple Silicon) floating audio visualizer bar + companion Audio Unit (AUv2) DAW send plugin.

## Architecture
- `Sources/SoundScopeIPC/` — Lock-free C11/C++20 POSIX shared memory IPC (`/soundscope_ipc_v1`, 8 stereo channels, 16384-frame ring buffer per slot). Shared by both the Swift app and the C++ AUv2 plugin.
- `Sources/SoundScopeDSP/` — `StereoRingBuffer` and `AudioAnalyzer` (`Accelerate`/`vDSP` 8192-pt Hann FFT, SIMD `vDSP_dotpr` pitch detection, low-passed Schmitt trigger, ITU-R BS.1770 K-weighted Momentary & Short-Term LUFS, 1024-pt stereo/XY metrics, 256-entry spectrogram palette LUTs).
- `Sources/SoundScope/` — Floating non-activating `NSPanel` app (`SoundScopeApp.swift`), `AudioEngine.swift` (Core Audio Process Tap, hardware input, AUv2 SHM receiver, silent test oscillators), and Metal GPU meter views (`MetalMeterViews.swift`, `MetalSpectrogramView.swift`, `ScopeBarView.swift`, `Theme.swift`).
- `Sources/SoundScopeVerify/` — Zero-dependency ground-truth DSP + IPC verification executable (`swift run -c release SoundScopeVerify`).
- `Plugin/AU/` — Native C++20 AUv2 effect plugin (`SoundScopeSend.component`, `aufx` / `SScp` / `TMcn`, bundle ID `sh.trav.soundscope.au`) with 1 inline parameter (`Send Channel` 1–8).

## Build & Verification Commands
```bash
# DSP + LUFS + shared-memory IPC verification suite
swift run -c release SoundScopeVerify

# Build & ad-hoc sign standalone app (build/SoundScope.app)
./build-app.sh release

# Build, install to ~/Library/Audio/Plug-Ins/Components/, and Apple-validate AUv2 plugin
./Plugin/AU/build-plugin.sh
auval -v aufx SScp TMcn

# Package distributable .dmg (set CODESIGN_IDENTITY + NOTARY_PROFILE for notarization)
./scripts/package-release.sh 0.4.0
```

## Important Constraints & Gotchas
- **Command Line Tools only (no Xcode `@State` macro plugin):** Avoid `@State` in SwiftUI views; store UI state in `ScopeUIState: ObservableObject` with `@Published` properties.
- **No `XCTest` on CLT-only setups:** Keep unit/DSP tests in the `SoundScopeVerify` executable target.
- **Swift 6.1 CI compatibility (`macos-15`):** Avoid deeply nested untyped closures/expressions in `AudioAnalyzer.swift` (split into typed helpers).
- **C/C++ IPC header (`SoundScopeIPC.h`):** Must compile cleanly under both C11 (`SoundScopeIPC.c`) and C++20 (`SoundScopeSendAU.cpp`).
- **Bundle IDs:** App = `sh.trav.soundscope`, AUv2 plugin = `sh.trav.soundscope.au`.
- **Releases & Homebrew:** Pushing an annotated `v*` tag triggers `.github/workflows/ci-release.yml` (verifies DSP/IPC, signs with Developer ID, notarizes + staples DMG, runs `auval`, publishes GitHub Release). `tmcinerney/homebrew-tap` (`Casks/soundscope.rb`) installs both `SoundScope.app` and `SoundScopeSend.component`.
