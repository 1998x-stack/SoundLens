import Foundation
import GRDB

extension Library {
    static func forgotten(_ db: Database, _ session: String) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM deletion_records WHERE entity_id=?)",
                          arguments: [session]) == true
    }

    public func forget(session: String, includingThoughts: Bool) throws {
        try maintenance.withLock { _ in
            guard try pool.read({ db in
                try Bool.fetchOne(db, sql: "SELECT state IN ('saved','incomplete') FROM sessions WHERE id=?",
                                  arguments: [session]) == true
            }) else { throw LibraryError.invalidState }
            // Persist intent independently. A crash between writes replays before the next read.
            try ledger.write { db in
                try db.execute(sql: """
                    INSERT INTO forgotten VALUES(?,?,?)
                    ON CONFLICT(session) DO UPDATE SET thoughts=max(thoughts,excluded.thoughts),deleted=excluded.deleted
                    """, arguments: [session,includingThoughts,Int64(Date().timeIntervalSince1970)])
            }
            try replay(on: pool)
        }
    }

    func replay(on writer: any DatabaseWriter) throws {
        let deleted = try ledger.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM forgotten").map { row -> (String, Bool, Int64) in
                (row["session"],row["thoughts"],row["deleted"])
            }
        }
        guard !deleted.isEmpty else { return }
        try writer.write { db in
            for (session, thoughts, at) in deleted {
                try db.execute(sql: """
                    INSERT INTO deletion_records VALUES(?,?,?)
                    ON CONFLICT(entity_id) DO UPDATE SET generation=max(generation,excluded.generation),
                        deleted_at=excluded.deleted_at
                    """, arguments: [session,thoughts ? 2 : 1,at])
                if thoughts {
                    try db.execute(sql: "DELETE FROM personal_thoughts WHERE session_id=?", arguments: [session])
                }
                try db.execute(sql: """
                    DELETE FROM source_intervals WHERE session_id=?
                    AND (? OR id NOT IN (SELECT source_id FROM thought_sources))
                    """, arguments: [session,thoughts])
                for table in ["segments","bookmarks","capture_gaps"] {
                    try db.execute(sql: "DELETE FROM \(table) WHERE session_id=?", arguments: [session])
                }
                try db.execute(sql: """
                    DELETE FROM sessions WHERE id=? AND NOT EXISTS(SELECT 1 FROM personal_thoughts WHERE session_id=?)
                    """, arguments: [session,session])
            }
        }
    }
}
