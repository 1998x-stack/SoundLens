import AppKit
import AVFoundation
import CoreAudio
import Synchronization

// Count delivery only. Do not retain a buffer, sample value, timestamp or device ID.
private final class Counters: Sendable {
    let callbacks = Atomic<Int>(0)
    let bytes = Atomic<Int>(0)
    let nonSilent = Atomic<Int>(0)

    func observe(_ buffers: UnsafePointer<AudioBufferList>) {
        guard buffers.pointee.mNumberBuffers > 0 else { return }
        let buffer = buffers.pointee.mBuffers
        guard let data = buffer.mData else { return }
        let count = Int(buffer.mDataByteSize)
        callbacks.wrappingAdd(1, ordering: .relaxed)
        bytes.wrappingAdd(count, ordering: .relaxed)
        // Test only whether *any* byte in the first channel buffer is nonzero.
        for i in 0..<count where data.load(fromByteOffset: i, as: UInt8.self) != 0 {
            nonSilent.wrappingAdd(1, ordering: .relaxed)
            break
        }
    }

    func report(_ source: String) {
        let calls = callbacks.load(ordering: .relaxed)
        let total = bytes.load(ordering: .relaxed)
        let signal = nonSilent.load(ordering: .relaxed)
        let status = calls > 0 && total > 0 && signal > 0 ? "signal" : "inconclusive"
        print("\(source) callbacks=\(calls) firstBufferBytes=\(total) nonzeroBuffers=\(signal) delivery=\(status)")
    }
}

private func probeMic() async {
    let initial = AVCaptureDevice.authorizationStatus(for: .audio)
    print("mic initialTCC=\(initial.rawValue)")
    if initial == .notDetermined {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
    }
    let status = AVCaptureDevice.authorizationStatus(for: .audio)
    guard status == .authorized else {
        print("mic BLOCKED TCC=\(status.rawValue)")
        return
    }
    print("mic authorized")
    let engine = AVAudioEngine()
    let node = engine.inputNode
    let format = node.outputFormat(forBus: 0)
    guard format.channelCount > 0, format.sampleRate > 0 else {
        print("mic BLOCKED input format unavailable")
        return
    }
    let counters = Counters()
    node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
        counters.observe(buffer.audioBufferList)
    }
    defer {
        engine.stop()
        node.removeTap(onBus: 0)
        counters.report("mic")
    }
    do {
        try engine.start()
        try await Task.sleep(for: .seconds(2))
    } catch {
        print("mic FAIL code=\((error as NSError).code)")
    }
}

private func check(_ operation: String, _ code: OSStatus) -> Bool {
    if code != noErr { print("system FAIL \(operation)=\(code)") }
    return code == noErr
}

private func probeSystem(withCount: Bool) async {
    let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    description.name = "SoundLens SDK probe"
    description.isPrivate = true
    description.muteBehavior = .unmuted
    var tap = AudioObjectID(kAudioObjectUnknown)
    guard check("createTap", AudioHardwareCreateProcessTap(description, &tap)) else { return }
    defer { _ = check("destroyTap", AudioHardwareDestroyProcessTap(tap)) }

    let properties: [String: Any] = [
        kAudioAggregateDeviceNameKey: description.name,
        kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
    ]
    var device = AudioObjectID(kAudioObjectUnknown)
    guard check("createAggregate", AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
    else { return }
    defer { _ = check("destroyAggregate", AudioHardwareDestroyAggregateDevice(device)) }

    let counters = Counters()
    var ioProc: AudioDeviceIOProcID?
    let creation = AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) { _, input, _, _, _ in
        counters.observe(input)
    }
    guard check("createIO", creation), let ioProc else { return }
    defer { _ = check("destroyIO", AudioDeviceDestroyIOProcID(device, ioProc)) }
    guard check("startIO", AudioDeviceStart(device, ioProc)) else { return }
    defer {
        _ = check("stopIO", AudioDeviceStop(device, ioProc))
        counters.report("system")
    }
    if withCount {
        // Explicit system-only retry. Never run speech output during a mic test.
        let count = Process()
        count.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        count.arguments = ["-r", "165", "One, two, three."]
        do { try count.run() }
        catch { print("system FAIL speech fixture launch") }
        try? await Task.sleep(for: .seconds(2))
        if count.isRunning { count.terminate() }
    } else {
        try? await Task.sleep(for: .seconds(2))
    }
}

@main
enum Live {
    @MainActor static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments == ["--live-counts"] || arguments == ["--system-count"] else { return }
        setbuf(stdout, nil)
        alarm(120)
        _ = NSApplication.shared
        if arguments == ["--live-counts"] {
            print("SoundLens SDK probe: mic then system, 2s each, counts only")
            await probeMic()
            print("mic finished, system test beginning")
            await probeSystem(withCount: false)
        } else {
            print("SoundLens SDK probe: system-only, spoken count, 2s")
            await probeSystem(withCount: true)
        }
        print("live probe finished")
    }
}
