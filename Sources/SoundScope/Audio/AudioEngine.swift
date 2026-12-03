import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import SoundScopeDSP
import SoundScopeIPC

enum AudioSourceKind: Equatable, Hashable, Identifiable {
    case systemAudio
    case process(pid: pid_t, name: String, objectID: AudioObjectID)
    case inputDevice(deviceID: AudioDeviceID, name: String)
    case pluginChannel(Int)
    case testSaw110
    case testStereo440

    var id: String {
        switch self {
        case .systemAudio: return "system"
        case .process(let pid, _, _): return "proc-\(pid)"
        case .inputDevice(let id, _): return "dev-\(id)"
        case .pluginChannel(let ch): return "plugin-ch-\(ch)"
        case .testSaw110: return "test-saw-110"
        case .testStereo440: return "test-stereo-440"
        }
    }

    var displayName: String {
        switch self {
        case .systemAudio: return "System Audio (All Apps)"
        case .process(_, let name, _): return "App: \(name)"
        case .inputDevice(_, let name): return "Input: \(name)"
        case .pluginChannel(let ch): return "Plugin: Send Ch \(ch)"
        case .testSaw110: return "Test: A2 Saw 110 Hz (Silent)"
        case .testStereo440: return "Test: A4 Stereo 440 Hz (Silent)"
        }
    }
}

final class AudioEngine: ObservableObject {
    let ringBuffer = StereoRingBuffer(capacity: 16384)

    @Published var availableSources: [AudioSourceKind] = [.systemAudio, .testSaw110, .testStereo440]
    @Published var selectedSource: AudioSourceKind = .systemAudio
    @Published var sampleRate: Double = 48000
    @Published var statusText: String = "Starting..."
    @Published var isRunning: Bool = false

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var activeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private var testTimer: DispatchSourceTimer?
    private var ipcTimer: DispatchSourceTimer?
    private var ipcShm: UnsafeMutablePointer<SoundScopeSharedMemory>?
    private var testSampleIndex: Int = 0

    private let ioQueue = DispatchQueue(label: "com.personal.SoundScope.audio", qos: .userInteractive)

    init() {
        ipcShm = soundscope_ipc_open()
        refreshSources()
    }

    deinit {
        stop()
        if let shm = ipcShm {
            soundscope_ipc_close(shm)
            ipcShm = nil
        }
    }

    func refreshSources() {
        var sources: [AudioSourceKind] = [.systemAudio]
        for ch in 1...Int(SOUNDSCOPE_MAX_CHANNELS) {
            sources.append(.pluginChannel(ch))
        }
        sources.append(contentsOf: listAudioProcesses())
        sources.append(contentsOf: listInputDevices())
        sources.append(.testSaw110)
        sources.append(.testStereo440)

        DispatchQueue.main.async {
            self.availableSources = sources
        }
    }

    func start(source: AudioSourceKind? = nil) {
        let target = source ?? selectedSource
        stop()

        DispatchQueue.main.async {
            self.selectedSource = target
            self.statusText = "Connecting..."
        }

        do {
            switch target {
            case .systemAudio:
                try startProcessTap(processObjectIDs: nil)
            case .process(_, _, let objectID):
                try startProcessTap(processObjectIDs: [objectID])
            case .inputDevice(let deviceID, _):
                try startInputDevice(deviceID: deviceID)
            case .pluginChannel(let ch):
                try startPluginReceiver(channel: ch)
            case .testSaw110:
                startTestGenerator(mode: .saw110)
            case .testStereo440:
                startTestGenerator(mode: .stereo440)
            }
            DispatchQueue.main.async {
                self.isRunning = true
                self.statusText = "\(Int(self.sampleRate)) Hz"
            }
        } catch {
            DispatchQueue.main.async {
                self.isRunning = false
                self.statusText = error.localizedDescription
            }
        }
    }

    func stop() {
        testTimer?.cancel()
        testTimer = nil
        ipcTimer?.cancel()
        ipcTimer = nil

        if activeDeviceID != kAudioObjectUnknown, let proc = ioProcID {
            AudioDeviceStop(activeDeviceID, proc)
            AudioDeviceDestroyIOProcID(activeDeviceID, proc)
        }
        ioProcID = nil
        activeDeviceID = kAudioObjectUnknown

        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }

        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = kAudioObjectUnknown
        }

        DispatchQueue.main.async {
            self.isRunning = false
        }
    }

    // MARK: - Silent Built-in Test Oscillator (for visual verification)

    private enum TestMode {
        case saw110
        case stereo440
    }

    private func startTestGenerator(mode: TestMode) {
        sampleRate = 48000
        testSampleIndex = 0
        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16))
        let framesPerTick = 768 // 48000 * 0.016
        var left = [Float](repeating: 0, count: framesPerTick)
        var right = [Float](repeating: 0, count: framesPerTick)
        let buffer = self.ringBuffer

        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let sr: Float = 48000.0
            let base = self.testSampleIndex
            for i in 0..<framesPerTick {
                let n = Float(base + i)
                switch mode {
                case .saw110:
                    let phase = (n * 110.0 / sr).truncatingRemainder(dividingBy: 1.0)
                    // Band-limited-ish gentle saw with slight stereo chorus detune
                    let phaseR = (n * 110.4 / sr).truncatingRemainder(dividingBy: 1.0)
                    left[i] = 0.35 * (2.0 * phase - 1.0)
                    right[i] = 0.35 * (2.0 * phaseR - 1.0)
                case .stereo440:
                    let l = 0.45 * sin(2 * Float.pi * 440.0 * n / sr)
                    let r = 0.45 * sin(2 * Float.pi * 440.0 * n / sr + 0.55)
                    left[i] = l
                    right[i] = r
                }
            }
            self.testSampleIndex += framesPerTick
            left.withUnsafeBufferPointer { lp in
                right.withUnsafeBufferPointer { rp in
                    buffer.pushPlanar(leftPtr: lp.baseAddress!, rightPtr: rp.baseAddress!, frameCount: framesPerTick)
                }
            }
        }
        testTimer = timer
        timer.resume()
    }

    // MARK: - Companion Plugin Shared-Memory Receiver (Audio Unit Send)

    private func startPluginReceiver(channel: Int) throws {
        if ipcShm == nil {
            ipcShm = soundscope_ipc_open()
        }
        guard let shm = ipcShm,
              let slot = soundscope_ipc_get_slot(shm, UInt32(max(0, min(Int(SOUNDSCOPE_MAX_CHANNELS) - 1, channel - 1)))) else {
            throw NSError(domain: "SoundScope", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Shared memory IPC unavailable"
            ])
        }

        let timer = DispatchSource.makeTimerSource(queue: ioQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(8))
        let maxFrames = 4096
        var left = [Float](repeating: 0, count: maxFrames)
        var right = [Float](repeating: 0, count: maxFrames)
        var readCursor = soundscope_ipc_slot_write_count(slot)
        let buffer = self.ringBuffer
        var lastLiveState = false
        var idleTicks = 0

        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let count = left.withUnsafeMutableBufferPointer { lp in
                right.withUnsafeMutableBufferPointer { rp in
                    soundscope_ipc_slot_read(slot, &readCursor, lp.baseAddress, rp.baseAddress, UInt32(maxFrames))
                }
            }
            if count > 0 {
                idleTicks = 0
                left.withUnsafeBufferPointer { lp in
                    right.withUnsafeBufferPointer { rp in
                        buffer.pushPlanar(leftPtr: lp.baseAddress!, rightPtr: rp.baseAddress!, frameCount: Int(count))
                    }
                }
                let sr = Double(soundscope_ipc_slot_sample_rate(slot))
                if sr > 0 && sr != self.sampleRate {
                    DispatchQueue.main.async { self.sampleRate = sr }
                }
                if !lastLiveState {
                    lastLiveState = true
                    DispatchQueue.main.async {
                        self.statusText = "Ch \(channel) · \(Int(sr > 0 ? sr : self.sampleRate)) Hz"
                    }
                }
            } else {
                idleTicks += 1
                if idleTicks == 75 {
                    let zeros = [Float](repeating: 0, count: 2048)
                    zeros.withUnsafeBufferPointer { zp in
                        buffer.pushPlanar(leftPtr: zp.baseAddress!, rightPtr: zp.baseAddress!, frameCount: zeros.count)
                    }
                }
                let live = soundscope_ipc_slot_is_live(slot, 1200) != 0
                if !live && (lastLiveState || idleTicks == 1) {
                    lastLiveState = false
                    DispatchQueue.main.async {
                        self.statusText = "Ch \(channel) · waiting for DAW..."
                    }
                }
            }
        }
        ipcTimer = timer
        timer.resume()
    }

    // MARK: - Core Audio Process Tap (macOS 14.2+)

    private func startProcessTap(processObjectIDs: [AudioObjectID]?) throws {
        guard #available(macOS 14.2, *) else {
            throw NSError(domain: "SoundScope", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Process Tap requires macOS 14.2+"
            ])
        }

        let tapDesc: CATapDescription
        if let ids = processObjectIDs {
            tapDesc = CATapDescription(stereoMixdownOfProcesses: ids)
        } else {
            tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        }
        tapDesc.name = "SoundScope Tap"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var newTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &newTapID)
        guard tapStatus == noErr else {
            throw NSError(domain: "SoundScope", code: Int(tapStatus), userInfo: [
                NSLocalizedDescriptionKey: "Tap failed (\(tapStatus)). Grant System Audio Recording in Settings > Privacy."
            ])
        }
        tapID = newTapID

        var streamDesc = AudioStreamBasicDescription()
        var descSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddr = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(tapID, &formatAddr, 0, nil, &descSize, &streamDesc) == noErr,
           streamDesc.mSampleRate > 0 {
            sampleRate = streamDesc.mSampleRate
        }

        let aggUID = "com.personal.SoundScope.agg.\(UUID().uuidString)"
        let tapEntry: [String: Any] = [
            kAudioSubTapUIDKey: tapDesc.uuid.uuidString,
            kAudioSubTapDriftCompensationKey: true
        ]
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SoundScope Tap Device",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [tapEntry]
        ]

        var newAggID: AudioDeviceID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAggID)
        guard aggStatus == noErr else {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
            throw NSError(domain: "SoundScope", code: Int(aggStatus), userInfo: [
                NSLocalizedDescriptionKey: "Aggregate device failed (\(aggStatus))"
            ])
        }
        aggregateDeviceID = newAggID

        try attachIOProc(to: aggregateDeviceID)
    }

    // MARK: - Hardware Input Device

    private func startInputDevice(deviceID: AudioDeviceID) throws {
        var sr: Float64 = 48000
        var size = UInt32(MemoryLayout<Float64>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &sr) == noErr, sr > 0 {
            sampleRate = sr
        }
        try attachIOProc(to: deviceID)
    }

    private func attachIOProc(to deviceID: AudioDeviceID) throws {
        let buffer = self.ringBuffer
        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, ioQueue) { _, inInputData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard !abl.isEmpty else { return }

            if abl.count >= 2,
               let lData = abl[0].mData?.assumingMemoryBound(to: Float.self),
               let rData = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                let frames = Int(abl[0].mDataByteSize) / MemoryLayout<Float>.size
                buffer.pushPlanar(leftPtr: lData, rightPtr: rData, frameCount: frames)
            } else if let data = abl[0].mData?.assumingMemoryBound(to: Float.self) {
                let channels = max(1, Int(abl[0].mNumberChannels))
                let frames = Int(abl[0].mDataByteSize) / (MemoryLayout<Float>.size * channels)
                buffer.pushInterleaved(data, frameCount: frames, channels: channels)
            }
        }
        guard status == noErr, let validProc = procID else {
            throw NSError(domain: "SoundScope", code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "IOProc creation failed (\(status))"
            ])
        }

        let startStatus = AudioDeviceStart(deviceID, validProc)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(deviceID, validProc)
            throw NSError(domain: "SoundScope", code: Int(startStatus), userInfo: [
                NSLocalizedDescriptionKey: "AudioDeviceStart failed (\(startStatus))"
            ])
        }

        activeDeviceID = deviceID
        ioProcID = validProc
    }

    // MARK: - Device & Process Enumeration

    private func listAudioProcesses() -> [AudioSourceKind] {
        guard #available(macOS 14.2, *) else { return [] }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        var results: [AudioSourceKind] = []
        var seenPIDs = Set<pid_t>()

        for objID in ids {
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(objID, &pidAddr, 0, nil, &pidSize, &pid) == noErr,
                  pid > 0, pid != myPID, !seenPIDs.contains(pid) else { continue }

            if let app = NSRunningApplication(processIdentifier: pid),
               let name = app.localizedName, !name.isEmpty {
                seenPIDs.insert(pid)
                results.append(.process(pid: pid, name: name, objectID: objID))
            }
        }
        return results.sorted { $0.displayName < $1.displayName }
    }

    private func listInputDevices() -> [AudioSourceKind] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var devices = [AudioDeviceID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devices) == noErr else {
            return []
        }

        var results: [AudioSourceKind] = []
        for devID in devices {
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(devID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }

            var nameRef: CFString?
            var nameSize = UInt32(MemoryLayout<CFString?>.size)
            var nameAddr = AudioObjectPropertyAddress(
                mSelector: kAudioObjectPropertyName,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = withUnsafeMutablePointer(to: &nameRef) { ptr in
                AudioObjectGetPropertyData(devID, &nameAddr, 0, nil, &nameSize, ptr)
            }
            if status == noErr, let cfName = nameRef {
                let name = cfName as String
                if !name.contains("SoundScope Tap") {
                    results.append(.inputDevice(deviceID: devID, name: name))
                }
            }
        }
        return results
    }
}
