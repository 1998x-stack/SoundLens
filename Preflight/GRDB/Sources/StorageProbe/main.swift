import Foundation
import GRDB

enum ProbeError: Error {
    case unexpected(String)
    case injected
}

func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw ProbeError.unexpected(message) }
}

func scalar(_ db: Database, _ sql: String) throws -> Int {
    guard let n = try Int.fetchOne(db, sql: sql) else { throw ProbeError.unexpected(sql) }
    return n
}

func reject(_ sql: String, in pool: DatabasePool) throws {
    do {
        try pool.write { try $0.execute(sql: sql) }
        throw ProbeError.unexpected("accepted invalid write: " + sql)
    } catch let e as DatabaseError where e.resultCode == .SQLITE_CONSTRAINT {
        return
    }
}

func read(_ path: String) throws -> String {
    try String(contentsOfFile: path, encoding: .utf8)
}

func migrations() throws -> DatabaseMigrator {
    let spec = try read("docs/specifications/06_DATA_ARCHITECTURE.md")
    let parts = spec.components(separatedBy: "```sql\n")
    try check(parts.count == 3, "expected two SQL blocks")
    let ddl = parts.dropFirst().map { $0.components(separatedBy: "```")[0] }
    var migrator = DatabaseMigrator()
    for (key, sql) in zip(["base", "supplement", "guards"],
                          ddl + [try read("Preflight/SQL/003_guards.sql")]) {
        migrator.registerMigration(key, foreignKeyChecks: .immediate) { db in
            try db.execute(sql: sql)
        }
    }
    return migrator
}

func verify(_ pool: DatabasePool, _ migrator: DatabaseMigrator) throws {
    try pool.read { db in
        try check(migrator.appliedMigrations(db) == ["base", "supplement", "guards"], "migration history")
        try check(String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok", "integrity")
        try check(Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil, "foreign keys")
        try check(scalar(db, "PRAGMA foreign_keys") == 1, "foreign keys disabled")
        try check(String.fetchOne(db, sql: "PRAGMA journal_mode") == "wal", "WAL disabled")
    }
}

func run() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    func open(_ name: String) throws -> DatabasePool {
        var config = Configuration()
        config.foreignKeysEnabled = true
        return try DatabasePool(path: folder.appendingPathComponent(name).path, configuration: config)
    }
    let pool = try open("live.sqlite")
    let migrator = try migrations()
    try migrator.migrate(pool, upTo: "supplement")
    try pool.write { db in
        try db.execute(sql: """
            INSERT INTO sessions(id,created_at,state) VALUES ('old',0,'saved');
            INSERT INTO segments VALUES ('one','old',0,100,''), ('two','old',50,101,'');
            """)
    }
    do {
        try migrator.migrate(pool)
        throw ProbeError.unexpected("migrated corrupt legacy intervals")
    } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
        try pool.read { db in
            try check(migrator.appliedMigrations(db) == ["base","supplement"], "failed migration recorded")
            try check(scalar(db, "SELECT count(*) FROM segments") == 2, "legacy data lost")
        }
    }
    try pool.write { try $0.execute(sql: "DELETE FROM segments WHERE id='two'") }
    try migrator.migrate(pool)
    try migrator.migrate(pool)
    try verify(pool, migrator)
    try pool.read { db in
        print("SQLite", try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown")
        try check(scalar(db, "SELECT count(*) FROM segments WHERE id='one'") == 1, "valid data lost")
    }
    print("PASS GRDB DatabasePool WAL, FK, forward migration, failure rollback and replay")
    let fixture = try read("Preflight/SQL/fixture.sql")
    let commit = try read("Preflight/SQL/commit.sql")
    try pool.write { try $0.execute(sql: fixture) }
    for sql in [
        "UPDATE transcript_units SET original='mutated' WHERE id='u1'",
        "INSERT INTO transcript_units VALUES ('x','s1','g1','a2','x',1,3,'x')",
        "INSERT INTO transcript_units VALUES ('x','s1','g1','a1','x',1,101,'x')",
        "INSERT INTO transcript_revisions VALUES ('x','u2',2,'ai','text',NULL,'r1')",
        "UPDATE ai_job_inputs SET unit_id='u2' WHERE id='i1'",
        "DELETE FROM sessions WHERE id='s1'"
    ] { try reject(sql, in: pool) }
    print("PASS immutable text, session and time bounds, parent, input and independent thought guards")
    let cursor = "SELECT cursor FROM ai_cursors WHERE segment_id='g1'"
    let match = "SELECT count(*) FROM search_fts WHERE search_fts MATCH 'epsilon'"
    let artifactCount = "SELECT count(*) FROM ai_artifacts"
    try pool.write { db in
        // Test-only instrumentation rolls back in the same transaction as the cursor.
        try db.execute(sql: """
            CREATE TABLE advances(value INTEGER NOT NULL);
            CREATE TRIGGER trace_cursor AFTER UPDATE ON ai_cursors
            BEGIN INSERT INTO advances VALUES(NEW.cursor); END;
            """)
    }
    let inputs = try pool.read { try scalar($0, "SELECT count(*) FROM ai_job_inputs") }
    try check(inputs == 2, "expected two job inputs")
    // Fail directly after the artifact and again after the full result, before COMMIT.
    guard let firstStatement = commit.firstIndex(of: ";") else { throw ProbeError.unexpected("empty fixture") }
    let artifact = String(commit[...firstStatement])
    var partial = 0
    for prefix in [artifact, commit] {
        do {
            try pool.write { db in
                try db.execute(sql: prefix)
                try check(scalar(db, artifactCount) == 1, "no artifact at injection point")
                throw ProbeError.injected
            }
        } catch ProbeError.injected {}
        let residue = try pool.read { db in
            try scalar(db, cursor) + scalar(db, match) + scalar(db, artifactCount)
                + scalar(db, "SELECT count(*) FROM knowledge_items")
        }
        if residue != 0 { partial += 1 }
    }
    try check(partial == 0, "partial transaction survived rollback")
    try pool.write { try $0.execute(sql: commit) }
    try reject(commit, in: pool)
    let sets = try pool.read { try scalar($0, artifactCount) }
    let advances = try pool.read { try Int.fetchAll($0, sql: "SELECT value FROM advances") }
    try check(sets == 1 && advances == [20], "duplicate artifact or cursor")
    try pool.read { db in
        try check(scalar(db, cursor) == 20, "cursor stalled")
        try check(scalar(db, match) == 1, "lost or duplicate artifact")
    }
    print("PASS atomic cursor, idempotent job and FTS rollback")
    // A read snapshot must stay stable while a separate WAL writer commits.
    let reader = try pool.makeSnapshot()
    let count = "SELECT count(*) FROM bookmarks"
    let before = try reader.read { try scalar($0, count) }
    try pool.write { db in
        try db.execute(sql: "INSERT INTO bookmarks VALUES ('fresh','s1',42,'fixture')")
    }
    let during = try reader.read { try scalar($0, count) }
    let after = try pool.read { try scalar($0, count) }
    let consistent = during == before && after == before + 1
    try check(consistent, "snapshot lost isolation or reader missed commit")
    let fkRejected: Bool
    do {
        try pool.write { db in
            try db.execute(sql: "INSERT INTO bookmarks VALUES ('bad','absent',0,'invalid')")
        }
        fkRejected = false
    } catch let error as DatabaseError where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY {
        fkRejected = true
    }
    try check(fkRejected, "orphan bookmark")
    let history = try pool.read { try migrator.appliedMigrations($0) }
    let journal = try pool.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
    try report("T-D01-1", ["journal": journal ?? "", "consistentRead": consistent,
                           "fkRejected": fkRejected, "duplicateMigrations": history.count - Set(history).count],
               details: ["readerCounts": [before, during, after], "migrations": history])
    print("PASS WAL snapshot isolation across a committed write")
    // A second, in-flight job cites the same unit. Its response arrives after deletion.
    try pool.write { db in
        try db.execute(sql: """
            INSERT INTO ai_jobs(id,segment_id,idempotency_key,snapshot_json,consent_generation,state)
            VALUES('j2','g1','second','{}',1,'running');
            INSERT INTO ai_job_inputs VALUES('late','j2','u1','r1',NULL,'c1');
            """)
    }
    let late = """
        INSERT INTO ai_artifacts VALUES('f2','j2','summary',1,'late','https://example.invalid','fixture','v1')
        """
    // Positive control for the same response before forgetting its source.
    do {
        try pool.write { db in
            try db.execute(sql: late)
            try check(scalar(db, artifactCount) == 2, "invalid late-result control")
            throw ProbeError.injected
        }
    } catch ProbeError.injected {}
    let copy = try open("private-test-copy.sqlite")
    // Private test copy only. Verify backup semantics, never publish this unsanitized file.
    try pool.backup(to: copy)
    try verify(copy, migrator)
    let ledgerPath = folder.appendingPathComponent("ledger.sqlite").path
    let ledger = try DatabaseQueue(path: ledgerPath)
    try ledger.write { db in
        try db.execute(sql: "CREATE TABLE forgotten(id TEXT NOT NULL PRIMARY KEY)")
        try db.execute(sql: "INSERT INTO forgotten VALUES ('u1')")
    }
    try ledger.close()
    let independent = try DatabaseQueue(path: ledgerPath)
    let deleted = try independent.read { db in try String.fetchAll(db, sql: "SELECT id FROM forgotten") }
    func applyLedger(_ db: Database) throws {
        for key in deleted {
            try db.execute(sql: "INSERT INTO deletion_records VALUES (?,1,15)", arguments: [key])
            try db.execute(sql: "DELETE FROM transcript_units WHERE id=?", arguments: [key])
        }
    }
    try pool.write { try applyLedger($0) }
    try reject(late, in: pool)
    try pool.read { db in
        try check(scalar(db, match) == 0 && scalar(db, artifactCount) == 0, "late live result")
    }
    try copy.write { db in
        try db.execute(sql: "INSERT INTO search_fts(search_fts) VALUES ('rebuild')")
        try check(scalar(db, match) == 1, "backup lost FTS")
        try db.execute(sql: "UPDATE consent_grants SET revoked_at=granted_at WHERE revoked_at IS NULL")
        try db.execute(sql: "UPDATE ai_jobs SET snapshot_json='{}'")
        try applyLedger(db)
        try check(scalar(db, "SELECT count(*) FROM consent_grants WHERE revoked_at IS NULL") == 0,
                  "grant restored active")
        for table in ["ai_jobs", "ai_artifacts", "knowledge_items", "source_references",
                      "search_documents", "transcript_revisions"] {
            try check(scalar(db, "SELECT count(*) FROM " + table) == 0, "stale " + table)
        }
        try check(scalar(db, match) == 0, "stale FTS hit")
        try check(scalar(db, "SELECT count(*) FROM personal_thoughts WHERE id='t1'") == 1, "lost thought")
    }
    try reject("INSERT INTO transcript_units VALUES ('u1','s1','g1','a1','e1',10,20,'alpha')", in: copy)
    try verify(copy, migrator)
    try reject(late, in: copy)
    try copy.read { db in
        let deletedRows = try scalar(db, "SELECT count(*) FROM transcript_units WHERE id='u1'")
        let derived = try scalar(db, "SELECT count(*) FROM search_fts WHERE search_fts MATCH 'epsilon OR zeta'")
        let stale = try scalar(db, artifactCount)
        let thoughts = try scalar(db, "SELECT count(*) FROM personal_thoughts WHERE id='t1'")
        try check([deletedRows, derived, stale, thoughts] == [0,0,0,1], "restored forgotten data")
        try report("T-D02-4", ["deletedRows": deletedRows, "derivedHits": derived, "staleCommits": stale,
                               "thoughts": thoughts],
                   details: ["generation": try scalar(db, "SELECT generation FROM deletion_records WHERE entity_id='u1'"),
                             "ledgerRows": deleted.count])
    }
    print("PASS independent file backup, integrity, FTS rebuild, external ledger and derivative deletion")

    let revoked = try open("revoked.sqlite")
    try migrator.migrate(revoked)
    try revoked.write { db in
        try db.execute(sql: fixture)
        try db.execute(sql: "UPDATE consent_grants SET revoked_at=30 WHERE id='ct'")
    }
    try reject(commit, in: revoked)
    try revoked.read { db in
        try check(scalar(db, cursor) == 0 && scalar(db, match) == 0, "stale AI result")
        try check(String.fetchOne(db, sql: "SELECT state FROM ai_jobs WHERE id='j1'") == "cancelled",
                  "pending request survived revocation")
    }
    let stale = try revoked.read { try scalar($0, artifactCount) }
    try check(stale == 0, "revoked artifact committed")
    try report("T-D01-3", ["partialCommits": partial, "artifactSets": sets, "cursorAdvances": advances.count,
                           "staleCommits": stale],
               details: ["inputs": inputs, "cursorHistory": advances, "injectionPoints": ["artifact", "precommit"]])
    print("PASS revocation and stale result rejection")
    try checkSearch(path: folder.appendingPathComponent("search.sqlite").path, migrator: migrator)
}

do {
    try run()
} catch {
    print("FAIL", error)
    exit(1)
}
