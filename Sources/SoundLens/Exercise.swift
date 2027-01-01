import AppKit
import Core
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
    let start = ContinuousClock.now
    model.start(fixture)
    var partial = false, signal = false, marked = false, hidden = false
    var prior: Int64 = 0
    var first: Double?
    while true {
        try await Task.sleep(for: .milliseconds(25))
        let live = model.live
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
    model.open(activate: false)
    let reopened = try Library(root: root)
    let timeline = try reopened.timeline(session: session)
    let units = timeline.filter { $0.kind == "external" }
    let sources = try reopened.sources()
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
    alarm(0)
}

private enum Failure: Error { case fixture, session, search }
