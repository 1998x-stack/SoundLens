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

private func probeSystem(withCount: Bool, selected: AudioObjectID? = nil,
                         trigger: FileHandle? = nil) async {
    let setupStart = ContinuousClock.now
    let description: CATapDescription
    if let selected {
        guard selected != kAudioObjectUnknown else { print("system FAIL unknown source"); return }
        description = CATapDescription(stereoMixdownOfProcesses: [selected])
    } else {
        description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    }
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
    if let trigger {
        // Do not spend the playback window on permission dialogs and aggregate setup.
        let started = ContinuousClock.now
        do {
            try trigger.write(contentsOf: Data([1]))
            print("tap setup duration=\(setupStart.duration(to: started))")
            try await Task.sleep(until: started + .seconds(2), clock: .continuous)
        } catch { print("system FAIL tone trigger") }
    } else if withCount {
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

// Standalone output-only child. Its stdout is a readiness pipe.
private func startLoop(_ player: AVAudioPlayerNode, _ buffer: AVAudioPCMBuffer) {
    // An asynchronous completion would wait for a looping buffer to finish.
    player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
    player.play()
}

private func playFixture() async throws {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800),
          let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadUnknown) }
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<Int(buffer.frameLength) {
        channel[i] = 0.005 * sin(2 * Float.pi * 440 * Float(i) / 48000)
    }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    try engine.start()
    defer { player.stop(); engine.stop() }
    player.volume = 0
    startLoop(player, buffer)
    try await Task.sleep(for: .milliseconds(350))
    guard let time = player.lastRenderTime, let position = player.playerTime(forNodeTime: time),
          position.sampleTime > 0 else { throw CocoaError(.fileReadUnknown) }
    print("ready")
    guard try FileHandle.standardInput.read(upToCount: 1) == Data([1]) else { return }
    player.volume = 1
    try await Task.sleep(for: .milliseconds(350))
    guard let currentTime = player.lastRenderTime,
          let current = player.playerTime(forNodeTime: currentTime),
          current.sampleTime > position.sampleTime else { throw CocoaError(.fileReadUnknown) }
    print("playing")
    try await Task.sleep(for: .milliseconds(1650))
    player.volume = 0
    // Parent closes the pipe when the tap finishes, including on setup failure.
    _ = try FileHandle.standardInput.read(upToCount: 1)
}

private func toneTap(global: Bool) async throws {
    let child = Process()
    let pipe = Pipe()
    child.executableURL = Bundle.main.executableURL
    child.arguments = ["--output-fixture"]
    let command = Pipe()
    child.standardInput = command
    child.standardOutput = pipe
    try child.run()
    let trigger = command.fileHandleForWriting
    defer {
        try? trigger.close()
        child.waitUntilExit()
        if child.terminationStatus != 0 { print("system FAIL fixture exit") }
    }
    guard pipe.fileHandleForReading.availableData == Data("ready\n".utf8) else {
        print("system FAIL fixture not rendering")
        return
    }
    func confirmPlayback() {
        if pipe.fileHandleForReading.availableData == Data("playing\n".utf8) {
            print("fixture advanced after tap start")
        } else {
            print("system FAIL playback unconfirmed")
        }
    }
    if global {
        print("fixture armed, explicitly selected global tap")
        await probeSystem(withCount: false, trigger: trigger)
        try? trigger.close()
        confirmPlayback()
        return
    }
    print("fixture rendering, scoping tap to output child only")
    var pid = child.processIdentifier
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var object = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let code = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
        &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
    guard check("translatePID", code) else { return }
    await probeSystem(withCount: false, selected: object, trigger: trigger)
    try? trigger.close()
    confirmPlayback()
}

@main
enum Live {
    @MainActor static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        setbuf(stdout, nil)
        if arguments == ["--output-fixture"] {
            alarm(125)
            do { try await playFixture() } catch { exit(1) }
            return
        }
        guard arguments == ["--live-counts"] || arguments == ["--system-count"]
                || arguments == ["--isolated-tone"] || arguments == ["--global-tone"] else { return }
        alarm(120)
        _ = NSApplication.shared
        if arguments == ["--isolated-tone"] || arguments == ["--global-tone"] {
            do { try await toneTap(global: arguments == ["--global-tone"]) }
            catch { print("system FAIL fixture launch") }
        } else if arguments == ["--live-counts"] {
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
