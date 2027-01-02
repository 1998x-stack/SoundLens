import AppKit
import Core
import Audio
import CryptoKit
import Foundation
import Storage

// Isolated fixture path. This entry point cannot start hardware capture.
@MainActor func exercise(_ model: Model, root: URL, fixture: URL) async throws {
    alarm(100)
    guard fixture.isFileURL, let bytes = try FileHandle(forReadingFrom: fixture).read(upToCount: 1 << 20),
          SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() ==
            "9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23",
          (try fixture.resourceValues(forKeys: [.fileSizeKey])).fileSize == bytes.count,
          model.panel?.isVisible == true, model.panel?.isKeyWindow == false else { throw Failure.fixture }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func cpu(_ sample: rusage) -> Double {
        let seconds = sample.ru_utime.tv_sec + sample.ru_stime.tv_sec
        let microseconds = Int(sample.ru_utime.tv_usec) + Int(sample.ru_stime.tv_usec)
        return Double(seconds) + Double(microseconds) / 1e6
    }
    try await Task.sleep(for: .seconds(2))
    var idle = rusage()
    getrusage(RUSAGE_SELF, &idle)
    model.locale = "en-US"
    func energy() throws -> UInt64 {
        var info = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        guard status == 0 else { throw Failure.session }
        return info.ri_energy_nj
    }
    let probe = CommandLine.arguments.contains("--repeat-exercise")
    let before = probe ? try energy() : 0
    let previous = model.live.session
    let start = ContinuousClock.now
    let trace = probe ? LatencyTrace() : nil
    model.start(fixture, trace: trace)
    var partial = false, signal = false, marked = false, hidden = false
    var prior: Int64 = 0
    var first: Double?
    while true {
        try await Task.sleep(for: .milliseconds(25))
        let live = model.live
        if let previous, live.session == previous { continue }
        signal = signal || live.levels.contains { $0 > 0 }
        guard live.elapsed >= prior else { throw Failure.session }
        prior = live.elapsed
        if live.phase == .recording {
            if !marked && live.elapsed > 300_000_000 {
                model.expanded = true
                model.sizePanel()
                model.hotkeys.model = model
                for _ in 0..<11 { model.hotkeys.accept(2, down: true) }
                model.hotkeys.accept(2, down: false)
                model.mark(true)
                marked = true
                model.panel?.orderOut(nil)
            }
            if marked && live.elapsed > 1_000_000_000 && !hidden {
                hidden = model.panel?.isVisible == false
                model.show()
            }
            if !live.partial.isEmpty && !partial {
                partial = true
                let time = start.duration(to: .now).components
                first = Double(time.seconds) + Double(time.attoseconds) / 1e18
            }
        }
        if live.phase == .idle, live.session != nil { break }
    }
    guard let session = model.live.session, model.live.notice.isEmpty, let first, partial, signal, hidden else {
        throw Failure.session
    }
    let after = probe ? try energy() : 0
    var ended = rusage()
    getrusage(RUSAGE_SELF, &ended)
    model.open(activate: false)
    let reopened = try Library(root: root)
    let timeline = try reopened.timeline(session: session)
    let units = timeline.filter { $0.kind == "external" }
    let sources = try reopened.sources().filter { $0.session == session }
    guard let row = units.first, model.window?.isVisible == true, sources.count == 1,
          timeline.filter({ $0.kind == "segment" }).count == 2,
          timeline.filter({ $0.kind == "bookmark" }).count == 1,
          try reopened.search(row.text).contains(where: { $0.id == row.id }),
          try FileManager.default.contentsOfDirectory(atPath: model.files.url.path).isEmpty
    else { throw Failure.search }
    model.query = row.text
    try await Task.sleep(for: .milliseconds(500))
    guard model.rows.contains(where: { $0.id == row.id }) else { throw Failure.search }
    var final = rusage()
    getrusage(RUSAGE_SELF, &final)
    print("UI library, hidden panel, repeated N, bookmark, search, cleanup OK. segments=2 sources=1 units=\(units.count)")
    print("partialSeconds=\(first) idleCPUSecondsOver2s=\(cpu(idle)-cpu(usage)) processCPUSeconds=\(cpu(final)-cpu(idle)) peakRSSBytes=\(final.ru_maxrss) thermal=\(ProcessInfo.processInfo.thermalState.rawValue)")
    if let trace {
        guard after >= before, sources.first?.incomplete == false else { throw Failure.session }
        // This hash-bound development clip has only plain English words.
        let words = units.map(\.text).joined(separator: " ").lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        let summary: [String:Any] = [
            "timestamps": trace.timestamps, "counters": trace.counters, "poll": first,
            "gaps": timeline.filter { $0.kind == "gap" }.count,
            "thermal": ProcessInfo.processInfo.thermalState.rawValue,
            "cpu": cpu(ended) - cpu(idle), "energyNJ": after - before, "peakBytes": ended.ru_maxrss,
            "wordsSHA256": SHA256.hash(data: Data(words.utf8)).map { String(format: "%02x", $0) }.joined()
        ]
        let encoded = try JSONSerialization.data(withJSONObject: summary, options: .sortedKeys)
        print("TIMING " + String(decoding: encoded, as: UTF8.self))
    }
    alarm(0)
}

private enum Failure: Error { case fixture, session, search }
