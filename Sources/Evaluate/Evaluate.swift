import Audio
import Core
import CryptoKit
import Foundation
import Storage

struct Clip: Decodable {
    let id, path, locale, sha256, split: String
}
enum Failure: Error { case fixture, lifecycle, cleanup, search }
struct Result: Encodable {
    let id: String
    var text: String?
    var error: Bool?
    var start, end: Double?
}

// This standalone developer tool accepts licensed file fixtures only. Never log text.
@main enum Evaluate {
    static func main() async throws {
        umask(0o077)
        let args = CommandLine.arguments
        if args.count == 4 && args[1] == "--long", let seconds = Int(args[2]), ["realtime","fast"].contains(args[3]) {
            setbuf(stdout,nil)
            try await longRun(seconds: seconds, realtime: args[3] == "realtime")
            return
        }
        guard args.count == 4, ["development","held-out","held-out-fast","all"].contains(args[3]) else { throw Failure.fixture }
        let manifest = URL(filePath: args[1])
        let output = URL(filePath: args[2])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let files = try AudioFiles(root: root)
        let manifestData = try Data(contentsOf: manifest)
        let hash = SHA256.hash(data: manifestData).map { String(format: "%02x", $0) }.joined()
        let expanded = args[3] == "held-out-fast"
        let split = expanded ? "held-out" : args[3]
        let expected = expanded ? "3efd94c9b1b37d09df8501d2f2809f786f586a0eb4d7d78f2d293975231d2c46" :
            "1afe63e69c92f19289a96d0fdc3adb54132cc04ae4fe5389603aed127ba02ddf"
        guard hash == expected else { throw Failure.fixture }
        let clips = try manifestData.split(separator: 10).map {
            try JSONDecoder().decode(Clip.self, from: $0)
        }.filter { $0.split == split || split == "all" }
        guard !clips.isEmpty else { throw Failure.fixture }
        try Data().write(to: output, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        var failed = 0, partials = 0, finals = 0, waveforms = 0, hits = 0
        var delays = [Double]()
        for clip in clips {
            alarm(100)
            let input = manifest.deletingLastPathComponent().appendingPathComponent(clip.path)
            let digest = SHA256.hash(data: try Data(contentsOf: input)).map { String(format: "%02x",$0) }.joined()
            guard digest == clip.sha256 else { throw Failure.fixture }
            let control = SessionController(library: library, folder: files.url)
            let before = ContinuousClock.now
            await control.start(.file(input), locale: clip.locale, retain: false, realtime: !expanded)
            var signal = false, partial = false
            for await state in control.updates {
                if !partial && !state.partial.isEmpty {
                    partial = true
                    let d = before.duration(to: .now).components
                    delays.append(Double(d.seconds) + Double(d.attoseconds) / 1e18)
                }
                if state.levels.contains(where: { $0 > 0 }) { signal = true }
                if state.phase == .idle { break }
            }
            let state = await control.snapshot
            guard let session = state.session else { throw Failure.lifecycle }
            let reopened = try Library(root: root)
            let rows = try reopened.timeline(session: session).filter { $0.kind == "external" }
            var result = Result(id: clip.id)
            if partial { partials += 1 }
            if signal { waveforms += 1 }
            if let first = rows.first, let last = rows.last,
               try library.sessions().first(where: { $0.id == session })?.state == "saved" {
                result.text = rows.map(\.text).joined(separator: " ")
                result.start = Double(first.start) / 1e9
                result.end = Double(last.end) / 1e9
                finals += rows.count
                if try reopened.search(first.text, session: session).contains(where: { $0.id == first.id }) { hits += 1 }
                for id in try library.sourceIDs(session: session, includingThoughts: true) {
                    if FileManager.default.fileExists(atPath: files.url.appendingPathComponent(id).path) { throw Failure.cleanup }
                }
            } else {
                result.error = true
                failed += 1
                print("Missing final or incomplete session, clip \(failed), notice present=\(!state.notice.isEmpty)")
            }
            try handle.write(contentsOf: JSONEncoder().encode(result) + Data([10]))
            try handle.synchronize()
            alarm(0)
        }
        print("file pipeline clips=\(clips.count) nonzeroWaveform=\(waveforms) partial=\(partials) finals=\(finals) failures=\(failed) firstUnitSearchHits=\(hits)")
        if !expanded && !delays.isEmpty { print("first partial from start including setup P95 seconds",delays.sorted()[Int(ceil(Double(delays.count)*0.95))-1]) }
        if failed > 0 || waveforms != clips.count || partials == 0 || hits != clips.count { exit(1) }
    }
}
