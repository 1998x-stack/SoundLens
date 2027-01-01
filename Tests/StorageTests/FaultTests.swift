import Foundation
import GRDB
@testable import Storage

#if SOUNDLENS_WRITER_FAULT
import AVFoundation
import Core
@testable import Audio

// App/fault.py launches a dedicated test binary. No kill path is compiled
// into the app, the default test process or any other executable.
@main private enum WriterFault {
    static let source = "00112233-4455-6677-8899-AABBCCDDEEFF"
    static let second: Int64 = 1_000_000_000

    static func main() async throws {
        guard ProcessInfo.processInfo.environment["SOUNDLENS_WRITER_FAULT"] == "1",
              CommandLine.arguments.count == 3 else { exit(64) }
        let root = URL(filePath: CommandLine.arguments[2])
        let store = try Library(root: root)
        let audio = try AudioFiles(root: root)
        let folder = audio.url.appendingPathComponent(source)
        let tail = folder.appendingPathComponent("00000001.partial.caf")
        if CommandLine.arguments[1] == "interrupt" {
            try store.begin(session: "session", segment: "part", retain: false)
            try store.openSource(session: "session", source: source, epoch: 1, kind: "external", at: 0, thought: false)
            try ChunkWriter.prepare(folder)
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000),
                  let channel = buffer.floatChannelData?[0] else { exit(2) }
            buffer.frameLength = 16000
            for i in 0..<16000 { channel[i] = Float(i % 8) / 256 }
            let writer = ChunkWriter(folder: folder, format: format)
            for _ in 0..<10 { try writer.write(buffer) }
            try store.append(session: "session", source: source, event: "first",
                             start: 0, end: 10 * second, text: "committed")
            try writer.write(buffer)
            guard writer.written == 176000,
                  try tail.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 > 0,
                  try audio.chunks(source).count == 1 else { exit(3) }
            try withExtendedLifetime(writer) {
                try store.pool.write { db in
                    try db.execute(sql: """
                        INSERT INTO transcript_units VALUES('pending','session','part',?,'second',?,?,'pending')
                        """, arguments: [source,10 * second,11 * second])
                    try Library.index(db, id: "pending", kind: "unit", text: "pending")
                    guard try Int.fetchOne(db, sql: "SELECT count(*) FROM search_fts WHERE search_fts MATCH 'pending'") == 1
                    else { exit(4) }
                    // Death before COMMIT. Neither Swift destructors nor SQLite's
                    // normal rollback run in the killed process.
                    kill(getpid(), SIGKILL)
                    exit(5)
                }
            }
        }
        let repaired = try store.recover()
        let sources = try store.sources()
        let candidates = try audio.reconcile(sources)
        let chunks = try audio.chunks(source)
        let rows = try store.timeline(session: "session")
        let control = SessionController(library: store, folder: audio.url)
        let recording = await control.snapshot.phase != .idle
        let sessions = try store.sessions()
        let gaps = rows.filter { $0.kind == "gap" && $0.start == 10 * second && $0.text.contains("unknown tail") }
        guard sessions.count == 1, sessions.first?.state == "incomplete",
              sources.count == 1, sources.first?.end == 10 * second, candidates.map(\.id) == [source],
              gaps.count == 1, !recording, FileManager.default.fileExists(atPath: tail.path),
              chunks.count == 1, let sealed = chunks.first, sealed.lastPathComponent == "00000000.caf",
              try AVAudioFile(forReading: sealed).length == 160000,
              rows.filter({ $0.kind == "external" }).map(\.text) == ["committed"],
              try store.search("committed").count == 1, try store.search("pending").isEmpty,
              try await store.pool.read({ try String.fetchOne($0, sql: "PRAGMA integrity_check") }) == "ok"
        else { exit(6) }
        let metrics: [String: Any] = [
            "repaired": repaired.count, "recording": recording, "sealed": chunks.count,
            "staged": FileManager.default.fileExists(atPath: tail.path), "gaps": gaps.count,
            "uncommittedHits": try store.search("pending").count
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: metrics), as: UTF8.self))
    }
}
#else
import Testing

struct FaultTests {
    @Test func fullWriterRollsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try Library(root: dir)
        try store.begin(session: "s", segment: "g", retain: false)
        try store.openSource(session: "s", source: "a", epoch: 1, kind: "external", at: 0, thought: false)
        try store.append(session: "s", source: "a", event: "first", start: 0, end: 1, text: "existing")
        let pages = try store.pool.writeWithoutTransaction { db in
            guard let count = try Int.fetchOne(db,sql: "PRAGMA page_count"),
                  try Int.fetchOne(db, sql: "PRAGMA max_page_count=\(count)") == count
            else { throw LibraryError.invalidState }
            return count
        }
        var full = false
        do {
            try store.append(session: "s", source: "a", event: "retry", start: 1, end: 2,
                             text: String(repeating: "overflow ", count: 131072))
        } catch let error as DatabaseError where error.resultCode == .SQLITE_FULL {
            full = true
        }
        try #require(full)
        #expect(try store.search("overflow").isEmpty)
        #expect(try store.search("existing").count == 1)
        #expect(try store.timeline(session: "s").filter { $0.kind == "external" }.count == 1)
        let raised = try store.pool.writeWithoutTransaction { db in
            try Int.fetchOne(db, sql: "PRAGMA max_page_count=\(pages + 1000)")
        }
        try #require(raised == pages + 1000)
        try store.append(session: "s", source: "a", event: "retry", start: 1, end: 2, text: "recovered")
        try store.finish(session: "s", at: 2, incomplete: false)
        let reopened = try Library(root: dir)
        #expect(try reopened.search("existing").count == 1)
        #expect(try reopened.search("recovered").count == 1)
        #expect(try reopened.pool.read { try String.fetchOne($0,sql: "PRAGMA integrity_check") } == "ok")
        print("GRDB SQLITE_FULL at page cap=\(pages), old hit intact, rollback and retry verified")
    }
}
#endif
