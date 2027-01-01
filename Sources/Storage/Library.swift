import Foundation
import GRDB
import Synchronization

public enum LibraryError: Error {
    case invalidState, invalidEvent, unavailableLedger, invalidBackup, exceedsLimit
}

public struct SourceInfo: FetchableRecord, Decodable, Identifiable, Hashable, Sendable {
    public let id, session, kind: String
    public let retain, incomplete, thought: Bool
    public let start: Int64
    public let end: Int64?
}

public struct SessionInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let created: Date
    public let state: String
    public let retain: Bool
    public let duration: Int64
}

public struct Entry: FetchableRecord, Codable, Identifiable, Hashable, Sendable {
    public let id, session, kind, text: String
    public let start, end: Int64
    public let source, segment, model, parent: String?
    public let version: Int
    public let revision: String
}

/// All mutators are transactions. Never called from the audio callback.
public final class Library: Sendable {
    let pool: DatabasePool
    let root: URL
    let ledger: DatabaseQueue
    // Serialize operations that span two files. Ordinary reads and commits use WAL.
    let maintenance = Mutex(())

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let libraryFile = root.appendingPathComponent("library.sqlite3")
        let ledgerFile = root.appendingPathComponent("deletions.sqlite3")
        let existing = fm.fileExists(atPath: libraryFile.path)
        guard !existing || fm.fileExists(atPath: ledgerFile.path) else { throw LibraryError.unavailableLedger }
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.prepareDatabase { db in try db.execute(sql: "PRAGMA synchronous=FULL") }
        ledger = try DatabaseQueue(path: ledgerFile.path, configuration: config)
        if existing {
            guard try ledger.read({ try $0.tableExists("forgotten") }) else { throw LibraryError.unavailableLedger }
        } else {
            try ledger.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS forgotten(
                        session TEXT NOT NULL PRIMARY KEY,
                        thoughts INTEGER NOT NULL CHECK(thoughts IN (0,1)),
                        deleted INTEGER NOT NULL
                    )
                    """)
            }
        }
        pool = try DatabasePool(path: libraryFile.path, configuration: config)
        if existing, try pool.read({ try Schema.migrator.hasCompletedMigrations($0) == false }) {
            let before = root.appendingPathComponent("before-migration.sqlite3")
            let copy = try DatabaseQueue(path: before.path)
            try pool.backup(to: copy)
            try copy.close()
        }
        try Schema.migrator.migrate(pool)
        try replay(on: pool)
    }

    static func requireChanged(_ db: Database) throws {
        guard db.changesCount == 1 else { throw LibraryError.invalidState }
    }

    public func sessions() throws -> [SessionInfo] {
        try pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, created_at, state, retention, max(
                    coalesce((SELECT max(coalesce(end_ns,start_ns)) FROM segments WHERE session_id=s.id),0),
                    coalesce((SELECT max(end_ns) FROM personal_thoughts WHERE session_id=s.id),0),
                    coalesce((SELECT max(end_ns) FROM source_intervals WHERE session_id=s.id),0)
                ) AS duration
                FROM sessions s ORDER BY created_at DESC, rowid DESC
                """).map { row in
                    SessionInfo(id: row["id"], created: Date(timeIntervalSince1970: row["created_at"]),
                                state: row["state"], retain: row["retention"], duration: row["duration"])
                }
        }
    }

    public func sources() throws -> [SourceInfo] {
        try pool.read { db in
            try SourceInfo.fetchAll(db, sql: """
                SELECT a.id, a.session_id session, a.kind, s.retention retain,
                    s.state != 'saved' incomplete,t.source_id IS NOT NULL thought, a.start_ns start, a.end_ns end
                FROM source_intervals a JOIN sessions s ON s.id=a.session_id
                LEFT JOIN thought_sources t ON t.source_id=a.id ORDER BY s.created_at,a.epoch
                """)
        }
    }

    public func sourceStart(_ source: String) throws -> Int64? {
        try pool.read { try Int64.fetchOne($0, sql: "SELECT start_ns FROM source_intervals WHERE id=?", arguments: [source]) }
    }

    public func sourceIDs(session: String, includingThoughts: Bool) throws -> [String] {
        try pool.read { db in
            try String.fetchAll(db, sql: """
                SELECT id FROM source_intervals WHERE session_id=?
                  AND (? OR id NOT IN (SELECT source_id FROM thought_sources)) ORDER BY epoch
                """, arguments: [session, includingThoughts])
        }
    }

    public func begin(session: String, segment: String, retain: Bool) throws {
        try pool.write { db in
            guard try !Self.forgotten(db, session) else { throw LibraryError.invalidState }
            try db.execute(sql: "INSERT INTO sessions VALUES (?,?,'recording',?)",
                           arguments: [session, Int64(Date().timeIntervalSince1970), retain])
            try Self.insertSegment(db, session, segment, 0)
        }
    }

    private static func insertSegment(_ db: Database, _ session: String, _ id: String, _ at: Int64) throws {
        let count = try Int.fetchOne(db, sql: "SELECT count(*) FROM segments WHERE session_id=?", arguments: [session]) ?? 0
        let title = "Segment \(count + 1)"
        try db.execute(sql: "INSERT INTO segments VALUES (?,?,?,NULL,?)", arguments: [id, session, at, title])
        try index(db, id: id, kind: "segment", text: title)
    }

    public func switchSegment(session: String, segment: String, at: Int64) throws {
        try pool.write { db in
            try db.execute(sql: "UPDATE segments SET end_ns=? WHERE session_id=? AND end_ns IS NULL",
                           arguments: [at,session])
            try Self.requireChanged(db)
            try Self.insertSegment(db, session, segment, at)
        }
    }

    public func openSource(session: String, source: String, epoch: Int, kind: String, at: Int64, thought: Bool) throws {
        try pool.write { db in
            guard (!thought || kind == "mic"), try !Self.forgotten(db, session) else { throw LibraryError.invalidState }
            try db.execute(sql: """
                INSERT INTO source_intervals SELECT ?,id,?,?,?,NULL FROM sessions
                WHERE id=? AND state IN ('recording','paused')
                """, arguments: [source,epoch,kind,at,session])
            try Self.requireChanged(db)
            if thought { try db.execute(sql: "INSERT INTO thought_sources VALUES (?)", arguments: [source]) }
        }
    }

    private static func close(_ db: Database, source: String, at: Int64) throws {
        try db.execute(sql: "UPDATE source_intervals SET end_ns=? WHERE id=? AND end_ns IS NULL", arguments: [at,source])
        try requireChanged(db)
        if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM thought_sources WHERE source_id=?)",
                             arguments: [source]) == true {
            let finals = try String.fetchAll(db, sql: """
                SELECT original FROM thought_finals WHERE source_id=? ORDER BY start_ns,rowid
                """, arguments: [source])
            let text = finals.joined(separator: " ")
            try db.execute(sql: """
                INSERT INTO personal_thoughts SELECT id,session_id,start_ns,end_ns,? FROM source_intervals WHERE id=?
                """, arguments: [text,source])
            try index(db, id: source, kind: "thought", text: text)
        }
    }

    public func closeSource(source: String, at: Int64) throws {
        try pool.write { try Self.close($0, source: source, at: at) }
    }

    @discardableResult
    public func append(session: String, source: String, event: String, start: Int64, end: Int64, text: String) throws -> String {
        try pool.write { db in
            guard !text.isEmpty, !event.isEmpty, start >= 0, end >= start,
                  let row = try Row.fetchOne(db, sql: """
                    SELECT end_ns, EXISTS(SELECT 1 FROM thought_sources WHERE source_id=a.id) thought
                    FROM source_intervals a WHERE id=? AND session_id=?
                    """, arguments: [source,session]) else { throw LibraryError.invalidEvent }
            let thought: Bool = row["thought"]
            let table = thought ? "thought_finals" : "transcript_units"
            if let old = try Row.fetchOne(db, sql: "SELECT * FROM \(table) WHERE source_id=? AND event_id=?",
                                          arguments: [source,event]) {
                let prior: String = old["original"]
                guard old["start_ns"] == start, old["end_ns"] == end, prior.utf8.elementsEqual(text.utf8)
                else { throw LibraryError.invalidEvent }
                return old["id"]
            }
            guard row.hasNull(atIndex: 0) else { throw LibraryError.invalidEvent }
            let id = UUID().uuidString
            if thought {
                try db.execute(sql: "INSERT INTO thought_finals VALUES(?,?,?,?,?,?)",
                               arguments: [id,source,event,start,end,text])
            } else {
                try db.execute(sql: """
                    INSERT INTO transcript_units SELECT ?,?,id,?,?,?,?,? FROM segments
                    WHERE session_id=? AND start_ns<=? AND (end_ns IS NULL OR ?<end_ns)
                    """, arguments: [id,session,source,event,start,end,text,session,start,start])
                try Self.requireChanged(db)
                try Self.index(db, id: id, kind: "unit", text: text)
            }
            return id
        }
    }

    public func gap(session: String, start: Int64, end: Int64, reason: String) throws {
        guard end >= start else { throw LibraryError.invalidEvent }
        try pool.write { db in
            try db.execute(sql: "INSERT INTO capture_gaps VALUES(?,?,?,?,?)",
                           arguments: [UUID().uuidString,session,start,end,reason])
        }
    }

    public func bookmark(session: String, at: Int64, label: String) throws {
        try pool.write { db in
            let id = UUID().uuidString
            try db.execute(sql: "INSERT INTO bookmarks VALUES(?,?,?,?)", arguments: [id,session,at,label])
            try Self.index(db, id: id, kind: "bookmark", text: label)
        }
    }

    public func state(session: String, value: String) throws {
        try pool.write { db in
            try db.execute(sql: """
                UPDATE sessions SET state=? WHERE id=? AND state IN ('paused','recording','finalizing')
                """, arguments: [value,session])
            try Self.requireChanged(db)
        }
    }

    private static func finish(_ db: Database, session: String, at: Int64, incomplete: Bool) throws {
        if let source = try String.fetchOne(db, sql: """
            SELECT id FROM source_intervals WHERE session_id=? AND end_ns IS NULL
            """, arguments: [session]) {
            try close(db, source: source, at: at)
        }
        try db.execute(sql: "UPDATE segments SET end_ns=? WHERE session_id=? AND end_ns IS NULL", arguments: [at,session])
        try requireChanged(db)
        try db.execute(sql: "UPDATE sessions SET state=? WHERE id=?", arguments: [incomplete ? "incomplete" : "saved",session])
        try requireChanged(db)
    }

    public func finish(session: String, at: Int64, incomplete: Bool) throws {
        try pool.write { try Self.finish($0, session: session, at: at, incomplete: incomplete) }
    }

    /// Recover only committed data. The interrupted tail has unknown duration.
    static func recover(_ db: Database) throws -> [String] {
        let pending = try String.fetchAll(db, sql: "SELECT id FROM sessions WHERE state IN ('recording','paused','finalizing')")
        for id in pending {
            let at = try Int64.fetchOne(db, sql: """
                SELECT max(value) FROM (
                    SELECT max(end) value FROM timeline WHERE session=:id
                    UNION ALL SELECT max(coalesce(end_ns,start_ns)) FROM source_intervals WHERE session_id=:id
                    UNION ALL SELECT max(c.end_ns) FROM audio_chunks c JOIN source_intervals a ON a.id=c.source_id
                        WHERE a.session_id=:id
                )
                """, arguments: ["id":id]) ?? 0
            try db.execute(sql: "INSERT INTO capture_gaps VALUES(?,?,?,NULL,'Interrupted • unknown tail')",
                           arguments: [UUID().uuidString,id,at])
            try finish(db, session: id, at: at, incomplete: true)
        }
        return pending
    }

    @discardableResult
    public func recover() throws -> [String] { try pool.write(Self.recover) }
}
