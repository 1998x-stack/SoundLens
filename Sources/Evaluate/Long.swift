import Audio
import AVFoundation
import Core
import CryptoKit
import Foundation
import Storage

// Repeated public-domain narration from the licensed LibriSpeech development
// fixture. This is a throughput test, never a substitute for a wall-clock soak.
private func repeatClip(_ input: URL, to output: URL, seconds: Int) throws {
    let bytes = try Data(contentsOf: input)
    let sha = SHA256.hash(data: bytes).map { String(format: "%02x",$0) }.joined()
    guard sha == "9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23" else { throw Failure.fixture }
    let file = try AVAudioFile(forReading: input)
    let format = file.processingFormat
    guard format.sampleRate == 16_000, format.channelCount == 1,
          let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80_000),
          let channel = pcm.floatChannelData?[0] else { throw Failure.fixture }
    channel.initialize(repeating: 0, count: 80_000)
    try file.read(into: pcm, frameCount: UInt32(file.length))
    pcm.frameLength = 80_000
    let sink = try AVAudioFile(forWriting: output, settings: format.settings)
    for _ in 0..<(seconds/5) { try sink.write(from: pcm) }
    sink.close()
}

func longRun(seconds: Int, realtime: Bool) async throws {
    guard [60,600,3600].contains(seconds) else { throw Failure.fixture }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let library = try Library(root: root)
    let audio = try AudioFiles(root: root)
    let file = root.appendingPathComponent("development.caf")
    try repeatClip(URL(filePath: ".state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac"),
                   to: file, seconds: seconds)
    let controller = SessionController(library: library, folder: audio.url)
    let begin = ContinuousClock.now
    let id = String(UUID().uuidString.prefix(8))
    let checkpoint = URL(filePath: ".state/runs/long-\(id).json")
    var last: Int64 = -1
    await controller.start(.file(file), locale: "en-US", retain: false, realtime: realtime)
    for await state in controller.updates {
        let progress = state.elapsed / 60_000_000_000
        if progress > last {
            last = progress
            try JSONEncoder().encode(["minutes":progress]).write(to: checkpoint, options: .atomic)
        }
        if state.phase == .idle { break }
    }
    let time = begin.duration(to: .now).components
    let elapsed = Double(time.seconds) + Double(time.attoseconds) / 1e18
    let reopened = try Library(root: root)
    guard let session = try reopened.sessions().first else { throw Failure.lifecycle }
    let rows = try reopened.timeline(session: session.id)
    let units = rows.filter { $0.kind == "external" }
    let gaps = rows.filter { $0.kind == "gap" }.count
    let windows = Set(units.map { $0.start / 60_000_000_000 }).count
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let files = try fm.contentsOfDirectory(atPath: audio.url.path).count
    print("sourceSeconds=\(seconds) realtime=\(realtime) elapsedSeconds=\(elapsed) RTF=\(elapsed/Double(seconds)) peakRSSBytes=\(usage.ru_maxrss)")
    print("finals=\(units.count) minutesWithFinalStart=\(windows) gaps=\(gaps) remainingAudioFolders=\(files) state=\(session.state) durationNS=\(session.duration)")
    guard session.state == "saved", session.duration == Int64(seconds)*1_000_000_000,
          windows == seconds/60, gaps == 0, files == 0,
          let first = units.first, !first.text.isEmpty, try !reopened.search(first.text).isEmpty
    else { throw Failure.lifecycle }
    try fm.removeItem(at: checkpoint)
}
