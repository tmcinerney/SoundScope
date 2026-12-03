import Accelerate
import CoreGraphics
import Foundation

public enum SpectrogramPalette: String, CaseIterable, Codable, Sendable {
    case magma
    case phosphor
    case amber
    case synthwave
    case mono
}

public struct AnalyzerSnapshot {
    public var spectrum: [Float]             // 0..1 normalized (-84..0 dB), 256 log-spaced bins
    public var peakHold: [Float]             // 0..1 normalized
    public var ghostSpectrum: [Float]?       // frozen reference spectrum
    public var scopeSamples: [Float]         // -1..1 pitch-locked waveform (256 pts)
    public var ghostScope: [Float]?          // frozen reference waveform
    public var vectorPoints: [(Float, Float)] // (L, R) pairs for Lissajous
    public var correlation: Float            // -1..+1
    public var peakLeftDB: Float             // -84..0 dB
    public var peakRightDB: Float            // -84..0 dB
    public var lufsMomentary: Float          // -70..0 LUFS (400 ms)
    public var lufsShortTerm: Float          // -70..0 LUFS (3.0 s)
    public var detectedHz: Float?            // fundamental frequency
    public var detectedNote: String?         // e.g. "F#1 · 46.2 Hz"
    public var spectrogramColumn: [UInt8]    // 128 * 4 RGBA bytes for GPU ring texture
    public var spectrogramImage: CGImage?
}

public final class AudioAnalyzer {
    public let fftSize = 8192
    public let spectrumBins = 256
    public let scopePoints = 256
    public let minFreq: Float = 20.0
    public let maxFreq: Float = 20000.0
    public let minDB: Float = -84.0
    public let maxDB: Float = 0.0

    public var palette: SpectrogramPalette = .magma {
        didSet {
            if oldValue != palette {
                colorLUT = Self.buildLUT(palette)
            }
        }
    }

    // Spectrogram dimensions & precomputed 256-color RGBA LUT
    public let specHeight = 128
    public var renderCPUSpectrogram: Bool
    private let specWidth = 220
    private var specPixels: [UInt8]
    private var specColumn: [UInt8]
    private var specColorSpace = CGColorSpaceCreateDeviceRGB()
    private var colorLUT: [(UInt8, UInt8, UInt8)]
    // FFT state
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup
    private var window: [Float]
    private var realBuf: [Float]
    private var imagBuf: [Float]
    private var windowed: [Float]
    private var magnitudes: [Float]

    // Working audio buffers
    private var leftBuf: [Float]
    private var rightBuf: [Float]
    private var monoBuf: [Float]
    private var lpScratch: [Float]

    // Smoothed state
    private var smoothedSpectrum: [Float]
    private var peakHold: [Float]
    private var ghostSpectrum: [Float]?
    private var ghostScope: [Float]?
    private var lastScope: [Float]
    private var smoothedPeakL: Float = -84
    private var smoothedPeakR: Float = -84
    private var smoothedCorr: Float = 1.0
    private var displayGain: Float = 1.0
    private var smoothedHz: Float?
    private var candidateHz: Float = 0
    private var candidateStreak: Int = 0
    private var pitchHoldFrames: Int = 0
    private var smoothedScopeWindow: Float = 960.0

    // ITU-R BS.1770 K-weighted loudness history (60 fps blocks: 24 = 400ms, 180 = 3.0s)
    private var lufsRing = [Float](repeating: 0, count: 180)
    private var lufsRingIdx: Int = 0
    private var lufsRingCount: Int = 0
    private var lufsMomentary: Float = -70.0
    private var lufsShortTerm: Float = -70.0

    private static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    public init(palette: SpectrogramPalette = .magma, renderCPUSpectrogram: Bool = false) {
        self.palette = palette
        self.renderCPUSpectrogram = renderCPUSpectrogram
        self.colorLUT = Self.buildLUT(palette)
        log2n = vDSP_Length(log2(Double(fftSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        realBuf = [Float](repeating: 0, count: fftSize / 2)
        imagBuf = [Float](repeating: 0, count: fftSize / 2)
        windowed = [Float](repeating: 0, count: fftSize)
        magnitudes = [Float](repeating: 0, count: fftSize / 2)

        leftBuf = [Float](repeating: 0, count: fftSize)
        rightBuf = [Float](repeating: 0, count: fftSize)
        monoBuf = [Float](repeating: 0, count: fftSize)
        lpScratch = [Float](repeating: 0, count: 2560)

        smoothedSpectrum = [Float](repeating: 0, count: spectrumBins)
        peakHold = [Float](repeating: 0, count: spectrumBins)
        lastScope = [Float](repeating: 0, count: scopePoints)
        specPixels = [UInt8](repeating: 0, count: specWidth * specHeight * 4)
        specColumn = [UInt8](repeating: 255, count: specHeight * 4)
        for i in stride(from: 3, to: specPixels.count, by: 4) {
            specPixels[i] = 255
        }
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    public func toggleFreeze() -> Bool {
        if ghostSpectrum != nil {
            ghostSpectrum = nil
            ghostScope = nil
            return false
        } else {
            ghostSpectrum = smoothedSpectrum
            ghostScope = lastScope
            return true
        }
    }

    public func clearPeaks() {
        peakHold = [Float](repeating: 0, count: spectrumBins)
    }

    public func process(ringBuffer: StereoRingBuffer, sampleRate: Double) -> AnalyzerSnapshot {
        ringBuffer.copyLatest(count: fftSize, intoLeft: &leftBuf, intoRight: &rightBuf)

        // Mono sum: (L + R) * 0.5
        vDSP_vadd(leftBuf, 1, rightBuf, 1, &monoBuf, 1, vDSP_Length(fftSize))
        var half: Float = 0.5
        vDSP_vsmul(monoBuf, 1, &half, &monoBuf, 1, vDSP_Length(fftSize))

        // 1. FFT Spectrum
        computeSpectrum(sampleRate: Float(sampleRate))

        // 2. Pitch detection + Pitch-locked Oscilloscope
        let detectedHz = detectPitch(sampleRate: Float(sampleRate))
        let noteStr = detectedHz.map { Self.formatNote(hz: $0) }
        let scope = extractPitchLockedScope(hz: detectedHz, sampleRate: Float(sampleRate))
        lastScope = scope

        // 3. Spectrogram column (always built for GPU; CPU CGImage only when requested)
        let specImg = updateSpectrogram()

        // 4. Stereo vectorscope, correlation, peak meters, and BS.1770 LUFS
        let (vecPts, corr, pL, pR) = computeStereoMetrics()
        computeLUFS()

        return AnalyzerSnapshot(
            spectrum: smoothedSpectrum,
            peakHold: peakHold,
            ghostSpectrum: ghostSpectrum,
            scopeSamples: scope,
            ghostScope: ghostScope,
            vectorPoints: vecPts,
            correlation: corr,
            peakLeftDB: pL,
            peakRightDB: pR,
            lufsMomentary: lufsMomentary,
            lufsShortTerm: lufsShortTerm,
            detectedHz: detectedHz,
            detectedNote: noteStr,
            spectrogramColumn: specColumn,
            spectrogramImage: specImg
        )
    }

    private func computeSpectrum(sampleRate: Float) {
        vDSP_vmul(monoBuf, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        let halfN = fftSize / 2
        realBuf.withUnsafeMutableBufferPointer { rPtr in
            imagBuf.withUnsafeMutableBufferPointer { iPtr in
                var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    let complexPtr = raw.bindMemory(to: DSPComplex.self).baseAddress!
                    vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfN))
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(halfN))
            }
        }

        let scale = 1.0 / Float(fftSize * fftSize)
        let binHz = sampleRate / Float(fftSize)
        let logMin = log10(minFreq)
        let logMax = log10(maxFreq)

        for i in 0..<spectrumBins {
            let t0 = Float(i) / Float(spectrumBins)
            let t1 = Float(i + 1) / Float(spectrumBins)
            let f0 = pow(10.0, logMin + t0 * (logMax - logMin))
            let f1 = pow(10.0, logMin + t1 * (logMax - logMin))

            let bf0 = f0 / binHz
            let bf1 = f1 / binHz

            let mag: Float
            if bf1 - bf0 < 1.0 {
                let mid = (bf0 + bf1) * 0.5
                let lo = max(1, min(halfN - 2, Int(floor(mid))))
                let frac = max(0, min(1, mid - Float(lo)))
                mag = magnitudes[lo] * (1.0 - frac) + magnitudes[lo + 1] * frac
            } else {
                let b0 = max(1, min(halfN - 1, Int(floor(bf0))))
                let b1 = max(b0, min(halfN - 1, Int(ceil(bf1))))
                var maxMag: Float = 0
                for b in b0...b1 {
                    if magnitudes[b] > maxMag { maxMag = magnitudes[b] }
                }
                mag = maxMag
            }

            let db = 10.0 * log10(max(mag * scale, 1e-12))
            let norm = max(0, min(1, (db - minDB) / (maxDB - minDB)))

            let prev = smoothedSpectrum[i]
            smoothedSpectrum[i] = norm > prev ? (prev * 0.25 + norm * 0.75) : (prev * 0.78 + norm * 0.22)

            if smoothedSpectrum[i] >= peakHold[i] {
                peakHold[i] = smoothedSpectrum[i]
            } else {
                peakHold[i] = max(0, peakHold[i] - 0.004)
            }
        }
    }

    /// Vectorized SIMD (`vDSP_dotpr`) autocorrelation pitch detector (32 Hz – 1400 Hz)
    /// with first-peak octave protection and temporal hysteresis.
    private func detectPitch(sampleRate: Float) -> Float? {
        let start = fftSize - 2048
        let len = 2048

        var energy: Float = 0
        monoBuf.withUnsafeBufferPointer { ptr in
            vDSP_dotpr(ptr.baseAddress! + start, 1, ptr.baseAddress! + start, 1, &energy, vDSP_Length(len))
        }
        let rms = sqrt(energy / Float(len))

        var rawHz: Float? = nil
        if rms > 0.002 {
            let minLag = max(24, Int(sampleRate / 1400.0))
            let maxLag = min(len / 2, Int(sampleRate / 32.0))
            if minLag < maxLag {
                let step = 2
                let searchCount = vDSP_Length((len / 2) / step)
                let lagCount = (maxLag - minLag) / step + 1
                var corrs = [Float](repeating: 0, count: lagCount)
                var maxCorr: Float = 0

                monoBuf.withUnsafeBufferPointer { ptr in
                    let base = ptr.baseAddress! + start
                    var normA: Float = 0
                    vDSP_dotpr(base, vDSP_Stride(step), base, vDSP_Stride(step), &normA, searchCount)

                    for idx in 0..<lagCount {
                        let lag = minLag + idx * step
                        let shifted = base + lag
                        var dot: Float = 0
                        var normB: Float = 0
                        vDSP_dotpr(base, vDSP_Stride(step), shifted, vDSP_Stride(step), &dot, searchCount)
                        vDSP_dotpr(shifted, vDSP_Stride(step), shifted, vDSP_Stride(step), &normB, searchCount)
                        let c = dot / (sqrt(normA * normB) + 1e-9)
                        corrs[idx] = c
                        if c > maxCorr { maxCorr = c }
                    }
                }

                if maxCorr > 0.72 {
                    let thresh = maxCorr * 0.88
                    var chosenIdx = -1
                    for idx in 1..<(lagCount - 1) {
                        let c = corrs[idx]
                        if c >= thresh && c >= corrs[idx - 1] && c >= corrs[idx + 1] {
                            chosenIdx = idx
                            break
                        }
                    }
                    if chosenIdx > 0 {
                        let y0 = corrs[chosenIdx - 1]
                        let y1 = corrs[chosenIdx]
                        let y2 = corrs[chosenIdx + 1]
                        let denom = y0 - 2 * y1 + y2
                        let delta = abs(denom) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (y0 - y2) / denom)) : 0
                        let exactLag = Float(minLag) + (Float(chosenIdx) + delta) * Float(step)
                        rawHz = sampleRate / exactLag
                    }
                }
            }
        }

        if let hz = rawHz {
            if let prev = smoothedHz, abs(hz - prev) / prev < 0.055 {
                smoothedHz = prev * 0.78 + hz * 0.22
                candidateStreak = 0
                pitchHoldFrames = 18
            } else if abs(hz - candidateHz) / max(1, candidateHz) < 0.055 {
                candidateStreak += 1
                candidateHz = candidateHz * 0.5 + hz * 0.5
                if candidateStreak >= 3 {
                    smoothedHz = candidateHz
                    candidateStreak = 0
                    pitchHoldFrames = 18
                }
            } else {
                candidateHz = hz
                candidateStreak = 1
            }
        } else {
            candidateStreak = 0
            if pitchHoldFrames > 0 {
                pitchHoldFrames -= 1
            } else {
                smoothedHz = nil
            }
        }

        return smoothedHz
    }

    private func extractPitchLockedScope(hz: Float?, sampleRate: Float) -> [Float] {
        let targetWindow: Float
        if let f = hz, f >= 32 {
            targetWindow = max(96, min(2400, (sampleRate / f) * 2.0))
        } else {
            targetWindow = sampleRate * 0.020
        }
        smoothedScopeWindow = smoothedScopeWindow * 0.80 + targetWindow * 0.20
        let windowSamples = Int(round(smoothedScopeWindow))

        // Noise-gated smooth auto-gain so audio fills the scope while silence stays flat
        var recentPeak: Float = 0
        let peakStart = fftSize - 2048
        for i in peakStart..<fftSize {
            let a = max(abs(leftBuf[i]), abs(rightBuf[i]))
            if a > recentPeak { recentPeak = a }
        }
        if recentPeak > 0.002 {
            let target = min(24.0, max(1.0, 0.78 / recentPeak))
            if target < displayGain {
                displayGain = displayGain * 0.30 + target * 0.70
            } else {
                displayGain = displayGain * 0.96 + target * 0.04
            }
        } else {
            displayGain = displayGain * 0.92 + 1.0 * 0.08
        }

        // Low-passed Schmitt trigger with sub-sample zero-crossing interpolation
        let searchEnd = fftSize - windowSamples - 3
        let searchStart = max(2, searchEnd - min(windowSamples, 2048))
        let searchLen = searchEnd - searchStart + 1
        if lpScratch.count < searchLen {
            lpScratch = [Float](repeating: 0, count: searchLen)
        }

        var lpState: Float = monoBuf[searchStart]
        var lpPeak: Float = 0
        for i in 0..<searchLen {
            lpState = lpState * 0.90 + monoBuf[searchStart + i] * 0.10
            lpScratch[i] = lpState
            let a = abs(lpState)
            if a > lpPeak { lpPeak = a }
        }

        let hyst = lpPeak * 0.12
        var triggerPos = Float(searchEnd)
        for idx in stride(from: searchLen - 1, through: 1, by: -1) {
            let curr = lpScratch[idx]
            let prev = lpScratch[idx - 1]
            if prev <= 0 && curr > 0 {
                let lookback = max(0, idx - 128)
                var dipped = false
                for k in stride(from: idx - 1, through: lookback, by: -1) {
                    if lpScratch[k] < -hyst {
                        dipped = true
                        break
                    }
                    if lpScratch[k] > hyst { break }
                }
                if dipped {
                    let frac = (curr - prev) > 1e-9 ? (-prev / (curr - prev)) : 0
                    triggerPos = Float(searchStart + idx - 1) + frac
                    break
                }
            }
        }

        var out = [Float](repeating: 0, count: scopePoints)
        let ratio = Float(windowSamples) / Float(scopePoints)
        let gain = displayGain
        for i in 0..<scopePoints {
            let pos = triggerPos + Float(i) * ratio
            let idx = min(fftSize - 2, max(0, Int(pos)))
            let frac = pos - Float(idx)
            let s = (monoBuf[idx] * (1 - frac) + monoBuf[idx + 1] * frac) * gain
            out[i] = max(-1.0, min(1.0, s))
        }
        return out
    }

    private func updateSpectrogram() -> CGImage? {
        // Build 1x128 RGBA column (y=0 is top = high freq) for Metal GPU ring texture
        for y in 0..<specHeight {
            let binIdx = min(spectrumBins - 1, Int(Float(specHeight - 1 - y) / Float(specHeight) * Float(spectrumBins)))
            let lutIdx = max(0, min(255, Int(smoothedSpectrum[binIdx] * 255.0)))
            let (r, g, b) = colorLUT[lutIdx]
            let cOff = y * 4
            specColumn[cOff] = r
            specColumn[cOff + 1] = g
            specColumn[cOff + 2] = b
            specColumn[cOff + 3] = 255
        }

        guard renderCPUSpectrogram else { return nil }

        let rowBytes = specWidth * 4
        specPixels.withUnsafeMutableBytes { raw in
            guard let basePtr = raw.baseAddress else { return }
            for y in 0..<specHeight {
                let rowPtr = basePtr + y * rowBytes
                memmove(rowPtr, rowPtr + 4, rowBytes - 4)
            }
        }

        let x = specWidth - 1
        for y in 0..<specHeight {
            let cOff = y * 4
            let offset = (y * specWidth + x) * 4
            specPixels[offset] = specColumn[cOff]
            specPixels[offset + 1] = specColumn[cOff + 1]
            specPixels[offset + 2] = specColumn[cOff + 2]
            specPixels[offset + 3] = 255
        }

        let data = Data(specPixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: specWidth,
            height: specHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: rowBytes,
            space: specColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// ITU-R BS.1770-4 K-weighted Momentary (400 ms) and Short-Term (3.0 s) LUFS.
    private func computeLUFS() {
        let count = 768 // ~16 ms at 48 kHz
        let start = fftSize - count

        let b10: Float = 1.53512485958697, b11: Float = -2.69169618940638, b12: Float = 1.19839281085285
        let a11: Float = -1.69065929318241, a12: Float = 0.73248077421585
        let a21: Float = -1.99004745483398, a22: Float = 0.99007225036621

        func kWeightedMeanSquare(_ buf: [Float]) -> Float {
            var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
            var u1: Float = 0, u2: Float = 0, v1: Float = 0, v2: Float = 0
            var sumSq: Float = 0
            for i in start..<fftSize {
                let x = buf[i]
                let y = b10 * x + b11 * x1 + b12 * x2 - a11 * y1 - a12 * y2
                x2 = x1; x1 = x; y2 = y1; y1 = y
                let v = y - 2.0 * u1 + u2 - a21 * v1 - a22 * v2
                u2 = u1; u1 = y; v2 = v1; v1 = v
                sumSq += v * v
            }
            return sumSq / Float(count)
        }

        let blockEnergy = kWeightedMeanSquare(leftBuf) + kWeightedMeanSquare(rightBuf)
        lufsRing[lufsRingIdx] = blockEnergy
        lufsRingIdx = (lufsRingIdx + 1) % lufsRing.count
        if lufsRingCount < lufsRing.count { lufsRingCount += 1 }

        let momN = min(24, lufsRingCount)
        var momSum: Float = 0
        for k in 0..<momN {
            let idx = (lufsRingIdx - 1 - k + lufsRing.count) % lufsRing.count
            momSum += lufsRing[idx]
        }
        let momMean = momSum / Float(max(1, momN))
        lufsMomentary = momMean > 1e-10 ? max(-70.0, -0.691 + 10.0 * log10(momMean)) : -70.0

        var stSum: Float = 0
        for k in 0..<lufsRingCount {
            stSum += lufsRing[k]
        }
        let stMean = stSum / Float(max(1, lufsRingCount))
        lufsShortTerm = stMean > 1e-10 ? max(-70.0, -0.691 + 10.0 * log10(stMean)) : -70.0
    }

    private func computeStereoMetrics() -> ([(Float, Float)], Float, Float, Float) {
        let count = 512
        let start = fftSize - count
        var sumLR: Float = 0
        var sumLL: Float = 0
        var sumRR: Float = 0
        var maxL: Float = 0
        var maxR: Float = 0

        var points: [(Float, Float)] = []
        points.reserveCapacity(256)

        for i in 0..<count {
            let l = leftBuf[start + i]
            let r = rightBuf[start + i]
            sumLR += l * r
            sumLL += l * l
            sumRR += r * r
            let al = abs(l)
            let ar = abs(r)
            if al > maxL { maxL = al }
            if ar > maxR { maxR = ar }
            if i % 2 == 0 {
                let gl = max(-1.0, min(1.0, l * displayGain))
                let gr = max(-1.0, min(1.0, r * displayGain))
                points.append((gl, gr))
            }
        }

        let corrRaw: Float
        if sumLL + sumRR < 1e-8 {
            corrRaw = 1.0
        } else {
            corrRaw = max(-1, min(1, sumLR / (sqrt(sumLL * sumRR) + 1e-9)))
        }
        smoothedCorr = smoothedCorr * 0.8 + corrRaw * 0.2

        let dbL = max(minDB, 20.0 * log10(max(maxL, 1e-6)))
        let dbR = max(minDB, 20.0 * log10(max(maxR, 1e-6)))
        smoothedPeakL = max(dbL, smoothedPeakL - 0.8)
        smoothedPeakR = max(dbR, smoothedPeakR - 0.8)

        return (points, smoothedCorr, smoothedPeakL, smoothedPeakR)
    }

    public static func formatNote(hz: Float) -> String {
        let midi = Int(round(69.0 + 12.0 * log2(Double(hz) / 440.0)))
        let note = noteNames[((midi % 12) + 12) % 12]
        let octave = (midi / 12) - 1
        return String(format: "%@%d · %.1f Hz", note, octave, hz)
    }

    private static func clampByte(_ x: Float) -> UInt8 {
        UInt8(min(255.0, max(0.0, x)))
    }

    private static func paletteColor(_ palette: SpectrogramPalette, _ t: Float) -> (UInt8, UInt8, UInt8) {
        switch palette {
        case .magma:
            return magmaColor(t)
        case .phosphor:
            let r = clampByte(powf(t, 2.2) * 190.0)
            let g = clampByte(powf(t, 0.85) * 255.0)
            let b = clampByte(powf(t, 1.8) * 140.0)
            return (r, g, b)
        case .amber:
            let r = clampByte(powf(t, 0.75) * 255.0)
            let g = clampByte(powf(t, 1.35) * 195.0)
            let b = clampByte(powf(t, 2.6) * 80.0)
            return (r, g, b)
        case .synthwave:
            let rf: Float = t < 0.5 ? (t * 360.0) : (180.0 + (t - 0.5) * 150.0)
            let gf: Float = t < 0.6 ? (t * 60.0) : (36.0 + (t - 0.6) * 537.5)
            let bf: Float = 28.0 + sinf(t * Float.pi) * 220.0
            return (clampByte(rf), clampByte(gf), clampByte(bf))
        case .mono:
            let v = clampByte(powf(t, 0.9) * 245.0)
            return (v, v, v)
        }
    }

    private static func buildLUT(_ palette: SpectrogramPalette) -> [(UInt8, UInt8, UInt8)] {
        var lut: [(UInt8, UInt8, UInt8)] = []
        lut.reserveCapacity(256)
        for i in 0..<256 {
            lut.append(paletteColor(palette, Float(i) / 255.0))
        }
        return lut
    }

    private static func magmaColor(_ t: Float) -> (UInt8, UInt8, UInt8) {
        let r: Float
        let g: Float
        let b: Float
        if t < 0.25 {
            let k = t / 0.25
            r = k * 45; g = k * 14; b = 16 + k * 90
        } else if t < 0.55 {
            let k = (t - 0.25) / 0.30
            r = 45 + k * 145; g = 14 + k * 40; b = 106 + k * 24
        } else if t < 0.82 {
            let k = (t - 0.55) / 0.27
            r = 190 + k * 60; g = 54 + k * 130; b = 130 - k * 85
        } else {
            let k = (t - 0.82) / 0.18
            r = 250 + k * 5; g = 184 + k * 70; b = 45 + k * 180
        }
        return (UInt8(min(255, max(0, r))), UInt8(min(255, max(0, g))), UInt8(min(255, max(0, b))))
    }
}
