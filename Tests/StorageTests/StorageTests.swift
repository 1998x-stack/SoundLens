import CryptoKit
import Foundation
import GRDB
import Testing
@testable import Storage

private let second: Int64 = 1_000_000_000

private func fixture(_ body: (Library,URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    try body(Library(root: dir.appendingPathComponent("data")), dir)
}

private func begin(_ db: Library) throws {
    try db.begin(session:"s",segment:"g",retain:false)
    try db.openSource(session:"s",source:"a",epoch:1,kind:"external",at:0,thought:false)
}

private func populate(_ db: Library) throws {
    try begin(db)
    try db.append(session:"s",source:"a",event:"e",start:second,end:2*second,text:"quartz")
    try db.bookmark(session:"s",at:second,label:"Chapter one")
    try db.closeSource(source:"a",at:2*second)
    try db.openSource(session:"s",source:"t",epoch:2,kind:"mic",at:3*second,thought:true)
    try db.append(session:"s",source:"t",event:"u",start:3*second,end:4*second,text:"memory")
    try db.append(session:"s",source:"t",event:"v",start:4*second,end:5*second,text:"point")
    try db.closeSource(source:"t",at:5*second)
    try db.finish(session:"s",at:5*second,incomplete:false)
}

private func report(_ test: String, _ values: [String:Any]) throws {
    let bytes = try JSONSerialization.data(withJSONObject:["test":test,"observed":values], options:.sortedKeys)
    print(String(decoding:bytes,as:UTF8.self))
}

@Suite(.serialized)
struct StorageTests {
    @Test func frozenMigrations() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 1...3 { root.deleteLastPathComponent() }
        let spec = try String(contentsOf:root.appending(path:"docs/specifications/06_DATA_ARCHITECTURE.md"),encoding:.utf8)
        let fences = spec.components(separatedBy:"```sql\n").dropFirst().map { $0.components(separatedBy:"```")[0] }
        let guards = try String(contentsOf:root.appending(path:"Preflight/SQL/003_guards.sql"),encoding:.utf8)
        #expect(Schema.migrations.prefix(3).map { $0.1 + "\n" } == fences + [guards])
    }

    @Test func immutableFinalAndReplay() throws {
        try fixture { db,_ in
            try begin(db)
            let raw = "不增加 15 mg"
            let digest = SHA256.hash(data: Data(raw.utf8))
            let first = try db.append(session:"s",source:"a",event:"e",start:1,end:4,text:raw)
            #expect(try db.append(session:"s",source:"a",event:"e",start:1,end:4,text:raw) == first)
            #expect(throws: LibraryError.self) {
                _ = try db.append(session:"s",source:"a",event:"e",start:1,end:4,text:"50 mg")
            }
            var overwrites = 0
            do {
                try db.pool.write { try $0.execute(sql:"UPDATE transcript_units SET original='50 mg'") }
                overwrites += 1
            } catch let error as DatabaseError { #expect(error.resultCode == .SQLITE_CONSTRAINT) }
            let opened = try Library(root: db.root)
            let units = try opened.timeline(session:"s").filter { $0.kind == "external" }
            let result = try #require(units.first)
            let same = digest == SHA256.hash(data:Data(result.text.utf8))
            #expect(same && units.count == 1 && overwrites == 0)
            try report("T-S04-1",["overwrites":overwrites,"rawRows":units.count,"digestUnchanged":same])
        }
    }

    @Test func segmentAndSourceBoundary() throws {
        try fixture { db,_ in
            try begin(db)
            #expect(throws: DatabaseError.self) {
                try db.openSource(session:"s",source:"b",epoch:2,kind:"mic",at:10,thought:true)
            }
            try db.switchSegment(session:"s",segment:"next",at:3)
            try db.append(session:"s",source:"a",event:"span",start:1,end:5,text:"Before")
            try db.append(session:"s",source:"a",event:"mark",start:3,end:6,text:"After")
            #expect(try db.search("Before").first?.segment == "g")
            #expect(try db.search("Before").first?.end == 5)
            #expect(try db.search("After").first?.segment == "next")
            #expect(throws: DatabaseError.self) { try db.closeSource(source:"a",at:4) }
            try db.closeSource(source:"a",at:6)
            try db.openSource(session:"s",source:"b",epoch:2,kind:"mic",at:6,thought:false)
            #expect(throws: LibraryError.self) {
                _ = try db.append(session:"s",source:"a",event:"late",start:5,end:7,text:"late")
            }
            #expect(throws: DatabaseError.self) {
                _ = try db.append(session:"s",source:"b",event:"early",start:5,end:7,text:"early")
            }
            #expect(try db.sourceStart("b") == 6)
            #expect(try db.sources().count == 2)
        }
    }

    @Test func atomicRollbackAndSearch() throws {
        try fixture { db,_ in
            try begin(db)
            try db.pool.write { db in
                try db.execute(sql:"""
                    CREATE TRIGGER inject BEFORE INSERT ON search_documents
                    BEGIN SELECT RAISE(ABORT,'fault'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) {
                _ = try db.append(session:"s",source:"a",event:"final",start:1,end:4,text:"quartz")
            }
            let aborted = try db.search("quartz").count
            let orphans = try db.timeline(session:"s").filter { $0.kind == "external" }.count
            try db.pool.write { try $0.execute(sql:"DROP TRIGGER inject") }
            try db.append(session:"s",source:"a",event:"final",start:1,end:4,text:"quartz")
            let retried = try db.search("quartz").count
            try db.finish(session:"s",at:4,incomplete:false)
            try db.forget(session:"s",includingThoughts:true)
            try db.rebuildIndex()
            let deleted = try db.search("quartz").count
            #expect(aborted == 0 && retried == 1 && deleted == 0 && orphans == 0)
            try report("T-D01-2",["hitsAfterAbort":aborted,"hitsAfterRetry":retried,"hitsAfterDelete":deleted,"orphanUnits":orphans])
        }
    }

    @Test func searchAndNormalization() throws {
        try fixture { db,_ in
            try begin(db)
            for (n,value) in ["研究 SQLite 版本 3.46", "ＳＱＬ 中 \"OR\"", "sql 中", "swift", "swift", "unrelated"].enumerated() {
                let t = Int64(n)
                try db.append(session:"s",source:"a",event:String(n),start:t,end:t+1,text:value)
            }
            let opened = try Library(root:db.root)
            let hits = try opened.search("SQLite")
            let version = try opened.pool.read {
                try String.fetchOne($0,sql:"SELECT tokenizer_version FROM search_documents WHERE entity_id=?",
                                    arguments:[hits.first?.id])
            }
            #expect(hits.count == 1 && version == Library.tokenizer)
            try report("T-K03-1",["tokenizer":String(version?.prefix(11) ?? ""),"sqliteHit":hits.count == 1,
                                   "versionRecorded":version == Library.tokenizer])
            #expect(try opened.search("SQLite",session:"other").isEmpty)
            #expect(try opened.search("研").count == 1)
            #expect(try opened.search("SQL 中 \"OR\"").count == 1)
            #expect(try opened.search("swift OR unrelated").isEmpty)
            #expect(try opened.search("\"\"()").isEmpty)
            let ties = try opened.search("swift").map(\.id)
            #expect(ties == ties.sorted() && ties.count == 2)
            try opened.rebuildIndex()
            #expect(try opened.search("swift").map(\.id) == ties)
        }
    }

    @Test func interruptedThought() throws {
        try fixture { db,_ in
            try db.begin(session:"s",segment:"g",retain:false)
            try db.openSource(session:"s",source:"t",epoch:1,kind:"mic",at:0,thought:true)
            try db.append(session:"s",source:"t",event:"u",start:1,end:2,text:"memory")
            let reopened = try Library(root: db.root)
            #expect(try reopened.recover() == ["s"])
            #expect(try reopened.recover().isEmpty)
            #expect(try reopened.sessions().first?.state == "incomplete")
            #expect(try reopened.sources().first?.end == 2)
            #expect(try reopened.search("memory").count == 1)
            #expect(try reopened.timeline(session:"s").filter { $0.kind == "gap" }.count == 1)
        }
    }

    @Test func forgetAndRestore() throws {
        try fixture { db,dir in
            try populate(db)
            let url = dir.appending(path:"test.zip")
            try db.backup(to:url)
            let expected = try db.search("memory").first?.start
            try db.forget(session:"s",includingThoughts:false)
            let opened = try Library(root:db.root)
            let personal = try opened.search("memory")
            let raw = try opened.search("quartz")
            #expect(personal.count == 1 && raw.isEmpty && personal.first?.start == expected)
            try report("T-P05-1",["thoughtHits":personal.count,"deletedHits":raw.count,
                                   "thoughtTimestampPreserved":personal.first?.start == expected])
            try opened.restore(from:url)
            #expect(try opened.search("memory").first?.start == 3*second)
            #expect(try opened.search("quartz").isEmpty)
            try opened.forget(session:"s",includingThoughts:true)
            try opened.restore(from:url)
            #expect(try opened.sessions().isEmpty)
            #expect(try opened.search("memory").isEmpty)
        }
    }
}

extension StorageTests {
    @Test func exportRoundTrip() throws {
        try fixture { library, dir in
            try populate(library)
            let raw = try #require(library.search("quartz").first)
            try library.pool.write { db in
                try db.execute(sql: """
                    INSERT INTO transcript_revisions VALUES('rev',?,1,'ai','quartz revised','test',NULL)
                    """, arguments: [raw.id])
                try Library.index(db, id: "rev", kind: "revision", text: "quartz revised")
            }
            let output = dir.appending(path: "export")
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            var readable = 0, captions = 0, ids = false
            for format in ExportFormat.allCases {
                let bytes = try library.export(session: "s", format: format)
                let dest = output.appending(path: "text." + format.rawValue)
                try bytes.write(to: dest)
                let text = try String(contentsOf: dest, encoding: .utf8)
                switch format {
                case .json:
                    struct Snapshot: Decodable {
                        let timeline, thoughtFinals: [Entry]
                        let schemaVersion: Int
                    }
                    let file = try JSONDecoder().decode(Snapshot.self, from: bytes)
                    ids = try file.timeline == library.timeline(session: "s")
                    try #require(ids && file.schemaVersion == 1 && file.thoughtFinals.count == 2)
                    #expect(file.timeline.first { $0.id == "rev" }?.parent == raw.id)
                case .md, .txt:
                    try #require([raw.id, "00:00:01.000", "00:00:02.000", "quartz revised", "Chapter one",
                                  "memory point", "source=" + raw.id].allSatisfy(text.contains))
                case .srt, .vtt:
                    let timings = text.components(separatedBy: "\n").filter { $0.contains(" --> ") }
                    let expected = [1,3,4].map { i in
                        let tick = format == .srt ? ",000" : ".000"
                        return "00:00:0\(i)\(tick) --> 00:00:0\(i+1)\(tick)"
                    }
                    try #require(timings == expected && text.contains("[Thought] memory") && !text.contains("revised"))
                    captions += 1
                }
                readable += 1
            }
            let files = try FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)
            let audio = files.filter { ExportFormat(rawValue:$0.pathExtension) == nil }.count
            try report("T-D03-1", ["readableFormats":readable,"jsonIDsPreserved":ids,
                                    "captionTimingValid":captions == 2,"audioFiles":audio])
        }
    }

    @Test func backupUnderWrite() throws {
        try fixture { library, dir in
            try populate(library)
            try library.pool.write { db in
                try db.execute(sql: """
                    INSERT INTO consent_grants VALUES('grant','https://example.invalid','session','s',1,0,NULL);
                    INSERT INTO audio_chunks VALUES('c','a',1,0,1,16000,1,1,'privateChunk.caf',NULL,4,'ready');
                    INSERT INTO ai_jobs(id,segment_id,idempotency_key,snapshot_json,consent_generation,state)
                        VALUES('j','g','k','privateSnapshot',1,'pending');
                    """)
            }
            let backup = dir.appending(path:"copy.zip")
            let start = DispatchSemaphore(value:0)
            let finish = DispatchSemaphore(value:0)
            let writer = DispatchGroup()
            writer.enter()
            DispatchQueue.global().async {
                defer { writer.leave() }
                do {
                    try library.pool.write { db in
                        try db.execute(sql: "INSERT INTO bookmarks VALUES('later','s',9,'in-flight')")
                        start.signal()
                        guard finish.wait(timeout: .now() + 10) == .success else { throw LibraryError.invalidState }
                    }
                } catch { Issue.record("Concurrent WAL writer failed") }
            }
            try #require(start.wait(timeout: .now() + 5) == .success)
            do { try library.backup(to:backup) }
            catch { finish.signal(); throw error }
            finish.signal()
            try #require(writer.wait(timeout: .now() + 5) == .success)
            #expect(try library.timeline(session:"s").contains(where: { $0.id == "later" }))
            let data = try Archive.unpack(from: backup)
            for canary in ["privateChunk.caf","privateSnapshot","in-flight"] {
                #expect(data.range(of: Data(canary.utf8)) == nil)
            }
            let restored = try Library(root:dir.appending(path:"copy"))
            try restored.restore(from: backup)
            let metrics = try restored.pool.read { db in
                (try String.fetchOne(db, sql:"PRAGMA integrity_check") ?? "",
                 try Int.fetchOne(db, sql:"SELECT count(*) FROM bookmarks WHERE id='later'") ?? -1,
                 try Int.fetchOne(db, sql:"SELECT count(*) FROM consent_grants WHERE revoked_at IS NULL") ?? -1,
                 try Int.fetchOne(db, sql:"SELECT count(*) FROM audio_chunks") ?? -1)
            }
            #expect(metrics.0 == "ok" && metrics.1 == 0 && metrics.2 == 0 && metrics.3 == 0)
            try report("T-D03-2",["integrity":metrics.0,"partialRows":metrics.1,
                                   "restoredActiveGrants":metrics.2,"temporaryFiles":metrics.3])
        }
    }

    @Test func rejectUnsafeArchiveAndMigrate() throws {
        try fixture { library, dir in
            try populate(library)
            let current = try library.export(session:"s", format:.json)
            let oldURL = dir.appending(path:"old.sqlite3")
            let old = try DatabaseQueue(path:oldURL.path)
            try Schema.migrator.migrate(old, upTo:"guards")
            try old.write { db in
                try db.execute(sql:"""
                    INSERT INTO sessions VALUES('old',0,'saved',0);
                    INSERT INTO segments VALUES('sg','old',0,5,'Demo');
                    INSERT INTO source_intervals VALUES('src','old',1,'external',0,5);
                    INSERT INTO transcript_units VALUES('unit','old','sg','src','evt',0,4,'amethyst');
                    """)
            }
            try old.close()
            let bytes = try Archive.pack(Data(contentsOf: oldURL))
            let source = dir.appending(path:"legacy.zip")
            try bytes.write(to: source)
            var traversal = bytes
            let central = try #require(bytes.range(of:Data([0x50,0x4b,0x01,0x02]),options:.backwards))
            var link = bytes
            link[central.lowerBound+5] = 3 // Unix host
            link[central.lowerBound+41] = 0xa1 // symlink mode
            traversal.replaceSubrange(30..<33, with: Data("../".utf8))
            var corrupt = bytes
            corrupt[100] ^= 1
            var huge = bytes
            huge.replaceSubrange(22..<26, with: Data(repeating: 255, count:4))
            let extra = try DatabaseQueue(path: oldURL.path)
            try extra.write { try $0.execute(sql: "CREATE TABLE altered(x TEXT)") }
            try extra.close()
            let unexpected = try Archive.pack(Data(contentsOf:oldURL))
            let invalid = dir.appending(path:"invalid.zip")
            var accepted = 0, changed = 0
            func reject(_ kind:String) throws {
                do { try library.restore(from:invalid); accepted += 1; print("Unexpectedly accepted",kind) }
                catch { /* expected rejection, verify active database independently */ }
                if try library.export(session:"s",format:.json) != current { changed += 1 }
            }
            for (kind,bytes) in [("path",traversal),("corrupt",corrupt),("size",huge),("schema",unexpected),("linkEntry",link)] {
                try bytes.write(to:invalid)
                try reject(kind)
            }
            let file = try FileHandle(forWritingTo:invalid)
            try file.truncate(atOffset:UInt64(Archive.limit+4096))
            try file.close()
            try reject("oversizedFile")
            try FileManager.default.removeItem(at:invalid)
            try FileManager.default.createSymbolicLink(at:invalid,withDestinationURL:source)
            try reject("symlink")
            try library.restore(from: source)
            let fk = try library.pool.read { try Row.fetchAll($0, sql:"PRAGMA foreign_key_check").count }
            let rebuilt = try library.search("amethyst").map(\.id) == ["unit"]
            #expect(accepted == 0 && changed == 0 && fk == 0 && rebuilt)
            try report("T-D03-3",["invalidAccepted":accepted,"liveChangesBeforeConfirm":changed,
                                   "foreignKeyErrors":fk,"ftsRebuilt":rebuilt])
        }
    }
}
