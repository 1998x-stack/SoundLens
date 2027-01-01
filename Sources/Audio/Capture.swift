import AVFoundation
import CoreAudio
import Synchronization

enum AudioFault: LocalizedError {
    case microphone, system(OSStatus), device, format, stalled, silent, lost(Int), folder
    case disk, archive, locale, assets, recognition, backlog, sink, interrupted

    var errorDescription: String? {
        switch self {
        case .microphone: "Allow microphone access in Privacy & Security, then retry."
        case .system(let code): "System audio unavailable (\(code)). Check System Audio Recording access and the output device."
        case .device: "Audio source interrupted or changed. Check the device and permissions."
        case .format: "Unsupported audio format."
        case .stalled: "No audio buffers. Check the selected source and its recording permission."
        case .silent: "No system audio signal. Check playback and System Audio Recording permission."
        case .lost(let count): "Audio gap. \(count) input buffers rejected."
        case .folder: "An empty, private recording directory is required."
        case .disk: "Not enough free space to continue recording."
        case .archive: "Could not write or verify the audio archive."
        case .locale: "Apple Speech does not support this language."
        case .assets: "Install Apple Speech assets for the selected language before recording."
        case .recognition: "Apple Speech could not complete transcription."
        case .backlog: "Apple Speech input queue full. Recording interrupted."
        case .sink: "Transcript delivery failed."
        case .interrupted: "Recording interrupted."
        }
    }
}

// The intent is invalidated immediately, even during permission dialogs or a
// synchronous device setup. It is never reset or reused by another epoch.
final class StopSignal: Sendable {
    private let value = Atomic<Bool>(false)
    var requested: Bool { value.load(ordering: .acquiring) }
    func request() { value.store(true, ordering: .releasing) }
}

// One callback producer and one writer consumer. Release/acquire publication transfers
// exclusive ownership of each slot. The callback only copies borrowed PCM into the
// preallocated storage. A new epoch uses a different ring, including after a failure.
final class CaptureRing: @unchecked Sendable {
    private let stop: StopSignal
    private let slots: UnsafeMutableRawPointer
    private let sizes: UnsafeMutablePointer<Int>
    private let capacity: Int
    private let maxFrames: Int
    private let channels: Int
    private let stride: Int
    private let read = Atomic<Int>(0)
    private let write = Atomic<Int>(0)
    private let closed = Atomic<Bool>(false)
    private let busy = Atomic<Bool>(false)
    private let losses = Atomic<Int>(0)
    private var expectedTime: Double? // producer only
    let format: AVAudioFormat

    var dropped: Int { losses.load(ordering: .acquiring) }
    var count: Int { write.load(ordering: .acquiring) - read.load(ordering: .acquiring) }

    init(input: AVAudioFormat, capacity: Int = 64, maxFrames: Int = 16384,
         stop: StopSignal = StopSignal()) throws {
        self.stop = stop
        guard input.commonFormat == .pcmFormatFloat32,
              (1...8).contains(input.channelCount), (8000...192000).contains(input.sampleRate),
              let format = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate,
                                         channels: input.channelCount) else { throw AudioFault.format }
        self.format = format
        self.channels = Int(input.channelCount)
        self.stride = input.isInterleaved ? Int(input.channelCount) : 1
        self.capacity = capacity
        self.maxFrames = maxFrames
        let bytes = capacity * maxFrames * channels * MemoryLayout<Float>.stride
        slots = .allocate(byteCount: bytes, alignment: 64)
        memset(slots, 0, bytes)
        sizes = .allocate(capacity: capacity)
        sizes.initialize(repeating: 0, count: capacity)
    }

    deinit {
        sizes.deinitialize(count: capacity)
        sizes.deallocate()
        slots.deallocate()
    }

    func close() { closed.store(true, ordering: .sequentiallyConsistent) }

    func push(_ input: UnsafePointer<AudioBufferList>, sampleTime: Double? = nil) {
        guard !busy.exchange(true, ordering: .sequentiallyConsistent) else {
            losses.wrappingAdd(1, ordering: .relaxed)
            return
        }
        defer { busy.store(false, ordering: .sequentiallyConsistent) }
        guard !closed.load(ordering: .sequentiallyConsistent), !stop.requested else { return }

        let next = write.load(ordering: .relaxed)
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard next - read.load(ordering: .acquiring) < capacity,
              buffers.count == channels / stride, dropped == 0 else {
            losses.wrappingAdd(1, ordering: .releasing)
            return
        }
        let bytes = Int(buffers[0].mDataByteSize)
        let frames = bytes / (stride * MemoryLayout<Float>.stride)
        guard frames > 0, frames <= maxFrames, frames * stride * MemoryLayout<Float>.stride == bytes else {
            losses.wrappingAdd(1, ordering: .releasing)
            return
        }
        if let sampleTime, let expectedTime, abs(sampleTime - expectedTime) > 0.5 {
            losses.wrappingAdd(1, ordering: .releasing)
            return
        }
        if let sampleTime { expectedTime = sampleTime + Double(frames) }
        let slot = next % capacity
        let base = slots.advanced(by: slot * maxFrames * channels * MemoryLayout<Float>.stride)
        for i in 0..<buffers.count {
            let buffer = buffers[i]
            guard buffer.mNumberChannels == stride, buffer.mDataByteSize == bytes,
                  let data = buffer.mData else {
                losses.wrappingAdd(1, ordering: .releasing)
                return
            }
            memcpy(base.advanced(by: i * bytes), data, bytes)
        }
        sizes[slot] = frames
        write.store(next + 1, ordering: .releasing)
    }

    func pull() throws -> AVAudioPCMBuffer? {
        let current = read.load(ordering: .relaxed)
        guard current < write.load(ordering: .acquiring) else { return nil }
        let slot = current % capacity
        let frames = sizes[slot]
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: .init(frames)),
              let planes = output.floatChannelData else { throw AudioFault.format }
        output.frameLength = .init(frames)
        let base = slots.advanced(by: slot * maxFrames * channels * MemoryLayout<Float>.stride)
        for channel in 0..<channels {
            if stride == 1 {
                let size = frames * MemoryLayout<Float>.stride
                memcpy(planes[channel], base.advanced(by: channel * size), size)
            } else {
                for i in 0..<frames {
                    planes[channel][i] = base.load(fromByteOffset: (i * stride + channel) * MemoryLayout<Float>.stride,
                                                   as: Float.self)
                }
            }
        }
        read.store(current + 1, ordering: .releasing)
        return output
    }

    var drained: Bool {
        closed.load(ordering: .sequentiallyConsistent)
            && !busy.load(ordering: .sequentiallyConsistent) && count == 0
    }
}

// All hardware operations are confined to the AudioEpoch actor. Closures only retain
// the ring, so a late callback cannot touch a replacement device or its buffers.
final class CaptureDevice {
    private var engine: AVAudioEngine?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var running = false
    private var ring: CaptureRing?

    deinit { try? close() }

    func microphone(stop: StopSignal) throws -> CaptureRing {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw AudioFault.microphone
        }
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let ring = try CaptureRing(input: node.outputFormat(forBus: 0), stop: stop)
        self.ring = ring
        #if canImport(AVFAudio, _version: 794)
        if #available(macOS 27, *) {
            try node.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, time in
                buffer.withUnsafeAudioBufferList {
                    ring.push($0, sampleTime: time.isSampleTimeValid ? Double(time.sampleTime) : nil)
                }
            }
        } else {
            legacyTap(node, ring)
        }
        #else
        legacyTap(node, ring)
        #endif
        self.engine = engine
        guard !stop.requested else { throw AudioFault.interrupted }
        try engine.start()
        return ring
    }

    @available(macOS, obsoleted: 27)
    private func legacyTap(_ node: AVAudioInputNode, _ ring: CaptureRing) {
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, time in
            ring.push(buffer.audioBufferList, sampleTime: time.isSampleTimeValid ? Double(time.sampleTime) : nil)
        }
    }

    private func check(_ code: OSStatus) throws {
        guard code == noErr else { throw AudioFault.system(code) }
    }

    private func tapFormat() throws -> AVAudioFormat {
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var description = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &description))
        guard let format = AVAudioFormat(streamDescription: &description) else { throw AudioFault.format }
        return format
    }

    func system(processID: Int32?, stop: StopSignal) throws -> CaptureRing {
        let description: CATapDescription
        if var pid = processID {
            guard pid > 0 else { throw AudioFault.device }
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var process = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process))
            guard process != kAudioObjectUnknown else { throw AudioFault.device }
            description = CATapDescription(stereoMixdownOfProcesses: [process])
        } else {
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        }
        description.name = "SoundLens"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))
        guard !stop.requested else { throw AudioFault.interrupted }
        let properties: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        try check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
        let ring = try CaptureRing(input: tapFormat(), stop: stop)
        self.ring = ring
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, stamp, _, _ in
            let time = stamp.pointee
            ring.push(input, sampleTime: time.mFlags.contains(.sampleTimeValid) ? time.mSampleTime : nil)
        })
        guard let proc else { throw AudioFault.device }
        guard !stop.requested else { throw AudioFault.interrupted }
        try check(AudioDeviceStart(device, proc))
        running = true
        return ring
    }

    func verify() throws {
        guard let ring else { return }
        if let engine {
            let current = engine.inputNode.outputFormat(forBus: 0)
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                  engine.isRunning, current.channelCount == ring.format.channelCount,
                  current.sampleRate == ring.format.sampleRate
            else { throw AudioFault.device }
        } else {
            let current = try tapFormat()
            guard current.channelCount == ring.format.channelCount,
                  current.sampleRate == ring.format.sampleRate else { throw AudioFault.device }
        }
    }

    func close() throws {
        ring?.close()
        ring = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            self.engine = nil
        }
        var failure: OSStatus = noErr
        func collect(_ status: OSStatus) {
            if failure == noErr { failure = status }
        }
        if let proc {
            if running { collect(AudioDeviceStop(device, proc)) }
            running = false
            collect(AudioDeviceDestroyIOProcID(device, proc))
            self.proc = nil
        }
        if device != kAudioObjectUnknown {
            collect(AudioHardwareDestroyAggregateDevice(device))
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            collect(AudioHardwareDestroyProcessTap(tap))
            tap = AudioObjectID(kAudioObjectUnknown)
        }
        try check(failure)
    }
}
