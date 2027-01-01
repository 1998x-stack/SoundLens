import Foundation
import GRDB
import Testing
@testable import Storage

private let origin = "https://example.invalid/v1/chat/completions"
private let model = "fixture"
private let raw = "15 mg"

private struct Fixture {
    let library: Library
    let id, second: String

    init(_ url: URL) throws {
        library = try Library(root: url)
        try library.begin(session: "s", segment: "g", retain: false)
        try library.openSource(session: "s", source: "e", epoch: 1, kind: "external", at: 0, thought: false)
        id = try library.append(session: "s", source: "e", event: "1", start: 0, end: 1, text: raw)
        second = try library.append(session: "s", source: "e", event: "2", start: 1, end: 2, text: "second")
        try library.closeSource(source: "e", at: 2)
        try library.openSource(session: "s", source: "t", epoch: 2, kind: "mic", at: 3, thought: true)
        try library.append(session: "s", source: "t", event: "3", start: 3, end: 4, text: "secret")
        try library.closeSource(source: "t", at: 4)
        try library.finish(session: "s", at: 4, incomplete: false)
    }

    func start(_ id: String, thoughts: Bool = false, manual: Bool = false) throws -> AnalysisJob? {
        try library.beginAnalysis(session: "s", id: id, provider: origin, model: model, thoughts: thoughts, manual: manual)
    }

    func count(_ sql: String) throws -> Int {
        try library.pool.read { try Int.fetchOne($0, sql: sql) ?? 0 }
    }

    var cursor: Int { get throws { try count("SELECT cursor FROM ai_cursors WHERE segment_id='g'") } }
}

private func run(_ action: (Fixture) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try action(Fixture(root))
}

@Suite(.serialized)
struct AnalysisTests {
    @Test func rawAndRevisions() throws {
        try run { f in
            let db = f.library
            let first = try #require(try f.start(f.id))
            #expect(try f.start(f.id) == nil)
            try db.validateAnalysis(first)
            try db.commitAnalysis(first, refined: "15 mg.", items: ["quartz", "zebra"])
            try db.commitAnalysis(first, refined: "15 mg.", items: ["quartz", "zebra"])
            #expect(throws: LibraryError.self) { try db.commitAnalysis(first, refined: "50 mg.", items: []) }
            #expect(try f.start(f.id) == nil)
            let second = try #require(try f.start(f.id, manual: true))
            #expect(second.text == raw)
            try db.commitAnalysis(second, refined: "15 mg!", items: [])
            #expect(try f.cursor == 1)
            let opened = try Library(root: db.root)
            let entries = try opened.timeline(session: "s")
            let edits = entries.filter { $0.kind == "revision" }
            let original = try #require(entries.first { $0.id == f.id })
            let changed = !original.text.utf8.elementsEqual(raw.utf8)
            let recorded = edits.allSatisfy { $0.model == model }
            let orphans = edits.filter { edit in
                edit.parent != (edit.version == 1 ? f.id : edits.first(where: { $0.version == edit.version - 1 })?.id)
            }.count
            #expect(!changed && recorded && orphans == 0 && edits.count == 2)
            print(#"{"test":"T-S04-2","observed":{"aiVersions":\#(edits.count),"orphanParents":\#(orphans),"originalChanged":\#(changed),"modelRecorded":\#(recorded)}}"#)
            #expect(try opened.search("quartz").first?.parent == f.id)
            #expect(try opened.search("zebra").first?.parent == f.id)
            #expect(try opened.pendingAnalysis(session: "s", provider: origin, model: model, thoughts: false) == [f.second])
        }
    }

    @Test func rollbackReopenAndRetry() throws {
        try run { f in
            let db = f.library
            let job = try #require(try f.start(f.id))
            try db.pool.write { db in
                try db.execute(sql: """
                    INSERT INTO ai_cursors VALUES('g',3);
                    CREATE TRIGGER inject BEFORE UPDATE ON ai_cursors BEGIN SELECT RAISE(ABORT,'fault'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) {
                try db.commitAnalysis(job, refined: "candidate", items: ["failure"])
            }
            #expect(try f.cursor == 3)
            #expect(try f.count("SELECT count(*) FROM ai_artifacts") == 0)
            #expect(try db.search("failure").isEmpty)
            #expect(try db.search("candidate").isEmpty)
            try db.pool.write { try $0.execute(sql: "DROP TRIGGER inject") }
            let resumed = try Library(root: db.root)
            try resumed.revokeAnalysis()
            #expect(throws: LibraryError.self) { try db.validateAnalysis(job) }
            let retry = try #require(try f.start(f.id))
            #expect(retry.id != job.id)
            #expect(throws: LibraryError.self) { try db.commitAnalysis(job, refined: nil, items: ["stale"]) }
            for _ in 0..<2 { try resumed.commitAnalysis(retry, refined: nil, items: ["committed"]) }
            #expect(try f.cursor == 4)
            let second = try #require(try f.start(f.second))
            for _ in 0..<2 { try resumed.commitAnalysis(second, refined: nil, items: ["verified"]) }
            #expect(try f.cursor == 5)
            #expect(try f.count("SELECT count(*) FROM ai_artifacts") == 2)
            #expect(try f.count("SELECT count(*) FROM ai_jobs WHERE attempts=2") == 1)
            #expect(try db.search("committed").count == 1)
        }
    }

    @Test func revocationAndIsolation() throws {
        try run { f in
            let db = f.library
            #expect(throws: LibraryError.self) { _ = try f.start("t") }
            #expect(throws: LibraryError.self) {
                _ = try db.beginAnalysis(session: "other", id: f.id, provider: origin, model: model, thoughts: true)
            }
            let personal = try #require(try f.start("t", thoughts: true))
            #expect(personal.thought && personal.text == "secret")
            #expect(throws: LibraryError.self) { try db.commitAnalysis(personal, refined: "invalid", items: []) }
            try db.commitAnalysis(personal, refined: nil, items: ["idea"])
            let job = try #require(try f.start(f.id))
            try db.revokeAnalysis()
            #expect(throws: LibraryError.self) { try db.commitAnalysis(job, refined: nil, items: ["stale"]) }
            let retry = try #require(try f.start(f.id))
            try db.cancelAnalysis(retry)
            #expect(throws: LibraryError.self) { try db.validateAnalysis(retry) }
            let late = try #require(try f.start(f.id))
            try db.forget(session: "s", includingThoughts: false)
            #expect(throws: LibraryError.self) { try db.commitAnalysis(late, refined: nil, items: ["resurrect"]) }
            #expect(try db.search("idea").first?.parent == "t")
            try db.forget(session: "s", includingThoughts: true)
            #expect(try db.search("idea").isEmpty)
            #expect(try f.count("SELECT count(*) FROM ai_artifacts") == 0)
        }
    }

    @Test func leaseExpiryAndParentGuard() throws {
        try run { f in
            let db = f.library
            let old = try #require(try f.start(f.id))
            try db.pool.write { try $0.execute(sql: "UPDATE ai_jobs SET lease_until=0") }
            #expect(throws: LibraryError.self) { try db.validateAnalysis(old) }
            let active = try #require(try f.start(f.id))
            let separate = try #require(try f.start(f.id, manual: true))
            try db.commitAnalysis(separate, refined: "another", items: [])
            #expect(throws: LibraryError.self) { try db.commitAnalysis(active, refined: nil, items: ["stale"]) }
            #expect(try db.search("stale").isEmpty)
            try db.cancelAnalysis(active)
            let attempt = try #require(try f.start(f.id))
            try db.cancelAnalysis(attempt)
            #expect(try f.start(f.id) == nil)
        }
    }
}
