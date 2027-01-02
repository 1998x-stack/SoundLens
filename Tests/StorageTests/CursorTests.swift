import Foundation
import GRDB
import Testing
@testable import Storage

@Suite(.serialized)
struct CursorTests {
    @Test func interruptedSet() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let origin = "https://example.invalid/fixture"
        func claim(_ db: Library, _ id: String) throws -> AnalysisJob {
            try #require(try db.beginAnalysis(session: "s", id: id, provider: origin, model: "fixture", thoughts: false))
        }
        func value(_ db: Library, _ sql: String) throws -> Int {
            try db.pool.read { try Int.fetchOne($0, sql: sql) ?? -1 }
        }
        let progress = "SELECT cursor FROM ai_cursors WHERE segment_id='g'"
        var ids = [String]()
        do {
            let db = try Library(root: root)
            try db.begin(session: "s", segment: "g", retain: false)
            try db.openSource(session: "s", source: "a", epoch: 1, kind: "external", at: 0, thought: false)
            for n: Int64 in 1...5 {
                let id = try db.append(session: "s", source: "a", event: String(n), start: n-1, end: n, text: "unit \(n)")
                if n <= 3 {
                    try db.commitAnalysis(claim(db, id), refined: nil, items: [])
                } else { ids.append(id) }
            }
            try db.finish(session: "s", at: 5, incomplete: false)
            try #require(try value(db, progress) == 3)
            let a = try claim(db,ids[0]), b = try claim(db,ids[1])
            try db.pool.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER interrupt BEFORE UPDATE ON ai_cursors WHEN NEW.cursor=5
                    BEGIN SELECT RAISE(ABORT,'second cursor'); END
                    """)
            }
            #expect(throws: DatabaseError.self) {
                try db.commitAnalysisSet([(a,nil,["quartz"]),(b,nil,["marble"])])
            }
        }
        let db = try Library(root: root)
        let afterAbort = try value(db, progress)
        try #require(afterAbort == 3)
        try #require(try value(db, "SELECT count(*) FROM ai_artifacts") == 3)
        try #require(try db.search("quartz").isEmpty)
        try #require(try db.search("marble").isEmpty)
        try db.pool.write { try $0.execute(sql:"DROP TRIGGER interrupt") }
        try db.revokeAnalysis()
        let a = try claim(db,ids[0]), b = try claim(db,ids[1])
        #expect(throws: LibraryError.self) { try db.commitAnalysisSet([]) }
        #expect(throws: LibraryError.self) { try db.commitAnalysisSet([(a,nil,[]),(a,nil,[])]) }
        for _ in 0..<2 {
            try db.commitAnalysisSet([(a,nil,["quartz"]),(b,nil,["marble"])])
        }
        #expect(throws: LibraryError.self) { try db.commitAnalysisSet([(a,nil,["changed"]),(b,nil,["marble"])]) }
        let reopened = try Library(root: root)
        let afterRetry = try value(reopened, progress)
        let sets = try value(reopened, "SELECT count(DISTINCT json_extract(body,'$.setID')) FROM ai_artifacts")
        let receipts = try value(reopened, "SELECT count(*) FROM ai_artifacts WHERE json_extract(body,'$.setID') IS NOT NULL")
        let done = try value(reopened, "SELECT count(*) FROM ai_jobs WHERE state='done'")
        try #require(afterRetry == 5 && sets == 1 && receipts == 2 && done == 5)
        try #require(try reopened.search("quartz").map(\.parent) == [ids[0]])
        try #require(try reopened.search("marble").map(\.parent) == [ids[1]])
        try #require(try reopened.search("changed").isEmpty)
        let row: [String: Any] = ["test":"T-K01-1",
            "observed":["cursorAfterAbort":afterAbort,"cursorAfterRetry":afterRetry,"resultSets":sets],
            "details":["done":done,"setReceipts":receipts,"abortAtCursor":5,"retryAttempts":2]]
        print(String(decoding: try JSONSerialization.data(withJSONObject:row, options:.sortedKeys), as:UTF8.self))
    }
}
