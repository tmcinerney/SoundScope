import Foundation
import SoundScopeDSP
import SoundScopeIPC

var failures = 0

func expect(_ condition: Bool, _ message: String) {
    if condition {
        print("  PASS: \(message)")
    } else {
        print("  FAIL: \(message)")
        failures += 1
    }
}

func runSignal(
    sr: Double = 48000,
    frames: Int = 12000,
    settleFrames: Int = 12,
    generator: (Int) -> (Float, Float)
) -> AnalyzerSnapshot {
    let rb = StereoRingBuffer(capacity: 16384)
    let az = AudioAnalyzer()
    var l = [Float](repeating: 0, count: frames)
    var r = [Float](repeating: 0, count: frames)
    for i in 0..<frames {
        (l[i], r[i]) = generator(i)
    }
    l.withUnsafeBufferPointer { lp in
        r.withUnsafeBufferPointer { rp in
            rb.pushPlanar(leftPtr: lp.baseAddress!, rightPtr: rp.baseAddress!, frameCount: frames)
        }
    }
    var snap = az.process(ringBuffer: rb, sampleRate: sr)
    for _ in 0..<settleFrames {
        snap = az.process(ringBuffer: rb, sampleRate: sr)
    }
    return snap
}

func binFreq(_ bin: Int, totalBins: Int = 256) -> Double {
    pow(10.0, log10(20.0) + (Double(bin) + 0.5) / Double(totalBins) * (log10(20000.0) - log10(20.0)))
}

print("SoundScopeDSP + IPC Verification Suite")

// 1. 440 Hz A4 Sine
do {
    let snap = runSignal { i in
        let s = 0.25 * sin(2 * Float.pi * 440.0 * Float(i) / 48000.0)
        return (s, s)
    }
    let hz = snap.detectedHz ?? 0
    let peakBin = snap.spectrum.enumerated().max(by: { $0.element < $1.element })!.offset
    let peakHz = binFreq(peakBin)
    expect(abs(hz - 440.0) <= 2.0, "A4 440Hz pitch detected (\(String(format: "%.1f", hz)) Hz)")
    expect(snap.detectedNote?.hasPrefix("A4") == true, "Note label is A4 (\(snap.detectedNote ?? "nil"))")
    expect(abs(peakHz - 440.0) <= 15.0, "Spectrum peaks at 440Hz (\(String(format: "%.1f", peakHz)) Hz)")
    expect(abs(snap.correlation - 1.0) <= 0.02, "Mono correlation = +1.00 (\(String(format: "%+.2f", snap.correlation)))")
    expect(abs(snap.peakLeftDB - (-12.04)) <= 0.3, "Peak level = -12.0 dBFS (\(String(format: "%.1f", snap.peakLeftDB)) dB)")
}

// 2. 110 Hz A2 Sawtooth + Harmonics
do {
    let snap = runSignal { i in
        let phase = (Float(i) * 110.0 / 48000.0).truncatingRemainder(dividingBy: 1.0)
        let s = 0.15 * (2.0 * phase - 1.0)
        return (s, s)
    }
    let hz = snap.detectedHz ?? 0
    let bin220 = Int(round((log10(220.0) - log10(20.0)) / (log10(20000.0) - log10(20.0)) * 256.0))
    let bin330 = Int(round((log10(330.0) - log10(20.0)) / (log10(20000.0) - log10(20.0)) * 256.0))
    expect(abs(hz - 110.0) <= 2.0, "A2 110Hz saw pitch detected (\(String(format: "%.1f", hz)) Hz)")
    expect(snap.spectrum[bin220] > 0.35 && snap.spectrum[bin330] > 0.30, "Sawtooth 2nd (220Hz) & 3rd (330Hz) harmonics present")
}

// 3. Stereo Out-of-Phase Correlation
do {
    let snap = runSignal(settleFrames: 25) { i in
        let s = 0.5 * sin(2 * Float.pi * 220.0 * Float(i) / 48000.0)
        return (s, -s)
    }
    expect(snap.correlation < -0.95, "Inverted stereo correlation -> -1.0 (\(String(format: "%+.2f", snap.correlation)))")
    expect(abs(snap.peakLeftDB - (-6.02)) <= 0.3, "Stereo peak = -6.0 dBFS (\(String(format: "%.1f", snap.peakLeftDB)) dB)")
}

// 4. Silence Noise Gate & Quiet -36 dBFS Auto-Gain
do {
    let silence = runSignal { _ in (0, 0) }
    let maxSil = silence.scopeSamples.map(abs).max() ?? 1
    expect(silence.detectedHz == nil && maxSil < 1e-6, "Silence stays flat (max=\(maxSil)) with no false note")

    let quiet = runSignal(settleFrames: 30) { i in
        let s = 0.0158 * sin(2 * Float.pi * 329.63 * Float(i) / 48000.0)
        return (s, s)
    }
    let maxQuiet = quiet.scopeSamples.map(abs).max() ?? 0
    expect(abs((quiet.detectedHz ?? 0) - 329.63) <= 3.0, "Quiet E4 (-36 dBFS) pitch detected (\(String(format: "%.1f", quiet.detectedHz ?? 0)) Hz)")
    expect(maxQuiet > 0.25, "Quiet -36 dBFS signal auto-gains cleanly in Scope (peak=\(String(format: "%.2f", maxQuiet)))")
}

// 5. Freeze / Ghost Trace
do {
    let rb = StereoRingBuffer(capacity: 16384)
    let az = AudioAnalyzer()
    var buf = [Float](repeating: 0, count: 10000)
    for i in 0..<buf.count {
        buf[i] = 0.4 * sin(2 * Float.pi * 440.0 * Float(i) / 48000.0)
    }
    buf.withUnsafeBufferPointer { p in
        rb.pushPlanar(leftPtr: p.baseAddress!, rightPtr: p.baseAddress!, frameCount: buf.count)
    }
    _ = az.process(ringBuffer: rb, sampleRate: 48000)
    let on = az.toggleFreeze()
    let frozen = az.process(ringBuffer: rb, sampleRate: 48000)
    let off = az.toggleFreeze()
    expect(on && frozen.ghostSpectrum != nil && frozen.ghostScope != nil && !off, "Freeze captures and clears ghost trace")
}

// 6. Shared-Memory Plugin IPC Round-Trip
do {
    let shm = soundscope_ipc_open()
    expect(shm != nil, "Shared memory IPC opened (/soundscope_ipc_v1)")
    if let shm, let slotMut = soundscope_ipc_get_slot_mut(shm, 7), let slot = soundscope_ipc_get_slot(shm, 7) {
        var cursor = soundscope_ipc_slot_write_count(slot)
        let n = 4096
        var srcL = [Float](repeating: 0, count: n)
        var srcR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let s = 0.5 * sin(2 * Float.pi * 261.63 * Float(i) / 48000.0)
            srcL[i] = s; srcR[i] = s
        }
        srcL.withUnsafeBufferPointer { lp in
            srcR.withUnsafeBufferPointer { rp in
                soundscope_ipc_slot_push(slotMut, lp.baseAddress, rp.baseAddress, UInt32(n), 48000)
            }
        }
        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        let readN = outL.withUnsafeMutableBufferPointer { lp in
            outR.withUnsafeMutableBufferPointer { rp in
                soundscope_ipc_slot_read(slot, &cursor, lp.baseAddress, rp.baseAddress, UInt32(n))
            }
        }
        let sr = soundscope_ipc_slot_sample_rate(slot)
        let live = soundscope_ipc_slot_is_live(slot, 1000)
        let maxErr = zip(srcL, outL).map { abs($0 - $1) }.max() ?? 1
        expect(readN == UInt32(n) && sr == 48000 && live == 1 && maxErr < 1e-6, "IPC round-trip exact (\(readN) frames @ \(sr) Hz, err=\(maxErr))")
        soundscope_ipc_close(shm)
    }
}

// 7. ITU-R BS.1770 K-Weighted LUFS Loudness (1 kHz stereo sine @ -12 dBFS peak -> ~-12.7 LUFS)
do {
    let snap = runSignal(settleFrames: 28) { i in
        let s = 0.25 * sin(2 * Float.pi * 1000.0 * Float(i) / 48000.0)
        return (s, s)
    }
    expect(abs(snap.lufsMomentary - (-12.7)) <= 0.8, "BS.1770 Momentary LUFS accurate (\(String(format: "%.1f", snap.lufsMomentary)) LUFS)")
    expect(abs(snap.lufsShortTerm - (-12.7)) <= 0.8, "BS.1770 Short-Term LUFS accurate (\(String(format: "%.1f", snap.lufsShortTerm)) LUFS)")
    expect(snap.spectrogramColumn.count == 128 * 4, "GPU spectrogram column is 128x4 RGBA bytes")
}

if failures > 0 {
    print("FAILED: \(failures) assertion(s)")
    exit(1)
}
print("ALL CHECKS PASSED")
