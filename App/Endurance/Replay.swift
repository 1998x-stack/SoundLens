import Audio
import AVFoundation
import Core
import CryptoKit
import Foundation
import Storage

// Built as a replacement entry point for Evaluate in an isolated source archive.
// The supervisor owns a fresh working directory per tier. Only this licensed
// development clip may be read. No live inputs or asset installation.
private enum Failure: Error { case fixture, interrupted, invalidSession }

private func prepare(seconds: Int) throws -> URL {
    let input = URL(filePath: "../clip.flac")
    let sha = SHA256.hash(data: try Data(contentsOf: input)).map { String(format: "%02x",$0) }.joined()
    guard sha == "9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23",
          [60, 3600, 14400, 28800, 86400, 259200].contains(seconds) else { throw Failure.fixture }
    let file = try AVAudioFile(forReading: input)
    let format = file.processingFormat
    guard format.sampleRate == 16_000, format.channelCount == 1, file.length <= 80_000,
          let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80_000),
          let channel = pcm.floatChannelData?[0] else { throw Failure.fixture }
    channel.initialize(repeating: 0, count: 80_000)
    try file.read(into: pcm, frameCount: UInt32(file.length))
    guard pcm.frameLength == file.length else { throw Failure.fixture }
    pcm.frameLength = 80_000
    let output = URL(filePath: "development.caf")
    let sink = try AVAudioFile(forWriting: output, settings: format.settings)
    for _ in 0..<(seconds/5) {
        guard getppid() != 1 else { throw Failure.interrupted }
        try sink.write(from: pcm)
    }
    sink.close()
    guard try AVAudioFile(forReading: output).length == Int64(seconds)*16_000 else { throw Failure.fixture }
    try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: output.path)
    return output
}

private func sample() -> [String:Int64] {
    var info = rusage_info_v6()
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
        }
    }
    let os = ProcessInfo.processInfo
    var values: [String:Int64] = ["thermal":Int64(os.thermalState.rawValue),
                                 "lowPower":os.isLowPowerModeEnabled ? 1 : 0]
    if status == 0 {
        values["processEnergyNJ"] = Int64(info.ri_energy_nj)
        values["processWrites"] = Int64(info.ri_diskio_byteswritten)
        values["maxFootprint"] = Int64(info.ri_lifetime_max_phys_footprint)
    }
    return values
}

@main struct Replay {
    static func main() async {
        do {
            guard CommandLine.arguments.count == 2, let seconds = Int(CommandLine.arguments[1])
            else { throw Failure.fixture }
            try await run(seconds: seconds)
        } catch {
            print("Replay failed. Error code \((error as NSError).code)")
            exit(1)
        }
    }

    static func run(seconds: Int) async throws {
        let input = try prepare(seconds: seconds)
        let root = URL(filePath: "store", directoryHint: .isDirectory)
        let library = try Library(root: root)
        let audio = try AudioFiles(root: root)
        let controller = SessionController(library: library, folder: audio.url)
        let trace = LatencyTrace()
        let begin = ContinuousClock.now
        let uptime = ProcessInfo.processInfo.systemUptime
        var last = begin - .seconds(2)
        await controller.start(.file(input), locale: "en-US", retain: false, realtime: true, trace: trace)
        for await state in controller.updates {
            let now = ContinuousClock.now
            guard state.phase == .idle || now - last >= .seconds(2) else { continue }
            guard getppid() != 1 else { throw Failure.interrupted }
            last = now
            let elapsed = begin.duration(to: now).components
            var metrics = sample()
            metrics["sessionNS"] = elapsed.seconds * 1_000_000_000 + elapsed.attoseconds / 1_000_000_000
            metrics["awakeNS"] = Int64((ProcessInfo.processInfo.systemUptime - uptime) * 1e9)
            metrics["sourceNS"] = state.elapsed
            metrics["idle"] = state.phase == .idle ? 1 : 0
            let counters = trace.counters
            for key in ["frames","droppedBuffers","queueDepth","queueHighWater","retries"] {
                metrics[key] = counters[key]
            }
            try JSONEncoder().encode(metrics).write(to: URL(filePath: "progress.json"), options: .atomic)
            if state.phase == .idle { break }
        }
        let reopened = try Library(root: root)
        let sessions = try reopened.sessions()
        guard sessions.count == 1, let session = sessions.first,
              session.state == "saved", session.duration == Int64(seconds)*1_000_000_000,
              try FileManager.default.contentsOfDirectory(atPath: audio.url.path).isEmpty,
              let first = try reopened.timeline(session: session.id).first(where: { $0.kind == "external" }),
              try !reopened.search(first.text).isEmpty else { throw Failure.invalidSession }
    }
}
