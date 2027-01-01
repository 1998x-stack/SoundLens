import CryptoKit
import Darwin
import Foundation
import GRDB
import zlib

/// Fixed two-entry ZIP (stored, no compression). The importer never interprets
/// external paths, permissions or compressed data. Accept only our byte layout.
enum Archive {
    static let limit = 128 * 1024 * 1024
    static let payload = "library.sqlite3"

    static func pack(_ data: Data) throws -> Data {
        guard data.count <= limit else { throw LibraryError.exceedsLimit }
        var zip = Data()
        var directory = Data()
        let sha = SHA256.hash(data: data).map { String(format: "%02x",$0) }.joined()
        let manifest = Data("{\"version\":1,\"library.sqlite3\":\"\(sha)\"}\n".utf8)
        for (name,bytes) in [(payload,data),("manifest.json",manifest)] {
            let offset = UInt32(zip.count)
            let crc = bytes.withUnsafeBytes { p in
                UInt32(crc32(0, p.bindMemory(to: Bytef.self).baseAddress, UInt32(bytes.count)))
            }
            let size = UInt32(bytes.count)
            var header = Data()
            // Minimum ZIP version 2, stored, DOS date 1980-01-01.
            for field: UInt16 in [20,0,0,0,33] { header.put(field) }
            header.put(crc)
            header.put(size)
            header.put(size)
            header.put(UInt16(name.utf8.count))
            header.put(UInt16(0))
            zip.put(UInt32(0x04034b50))
            zip += header
            zip += Data(name.utf8)
            zip += bytes
            directory.put(UInt32(0x02014b50))
            directory.put(UInt16(20))
            directory += header
            directory += Data(repeating: 0, count: 10)
            directory.put(offset)
            directory += Data(name.utf8)
        }
        let offset = UInt32(zip.count)
        zip += directory
        zip.put(UInt32(0x06054b50))
        for field: UInt16 in [0,0,2,2] { zip.put(field) }
        zip.put(UInt32(directory.count))
        zip.put(offset)
        zip.put(UInt16(0))
        return zip
    }

    static func unpack(from url: URL) throws -> Data {
        // URL resource values can be stale after a path replacement. Check the
        // actual descriptor, never follow the last component or block on a FIFO.
        guard url.isFileURL else { throw LibraryError.invalidBackup }
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw LibraryError.invalidBackup }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor,&info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= limit + 1024, info.st_size > 1024,
              let zip = try file.read(upToCount: limit+1025), zip.count == info.st_size
        else { throw LibraryError.invalidBackup }
        let size = zip.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 22, as: UInt32.self))) }
        let start = 30 + payload.utf8.count
        guard size > 0, size <= limit, start + size <= zip.count else { throw LibraryError.invalidBackup }
        let payload = zip.subdata(in: start..<(start+size))
        guard try pack(payload) == zip else { throw LibraryError.invalidBackup }
        return payload
    }
}

private extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

extension Library {
    private func staged<T>(_ operation: (URL) throws -> T) throws -> T {
        let folder = root.appendingPathComponent("stage-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        return try operation(folder.appendingPathComponent(Archive.payload))
    }

    static func scrub(_ db: Database) throws {
        try db.execute(sql: """
            UPDATE consent_grants SET revoked_at=granted_at WHERE revoked_at IS NULL;
            UPDATE ai_jobs SET snapshot_json='{}';
            UPDATE ai_jobs SET state='cancelled', lease_until=NULL WHERE state IN ('running','pending');
            DELETE FROM audio_chunks;
            UPDATE sessions SET retention=0;
            """)
        _ = try recover(db)
    }

    private static func validate(_ db: Database) throws {
        guard try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
              try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil
        else { throw LibraryError.invalidBackup }
    }

    public func backup(to url: URL) throws {
        // A user-selected destination must never replace a live database or its ledger.
        guard url.isFileURL,
              !url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
        else { throw LibraryError.invalidBackup }
        try maintenance.withLock { _ in
            try staged { path in
                let copy = try DatabaseQueue(path: path.path)
                try pool.backup(to: copy)
                try copy.write(Self.scrub)
                try copy.writeWithoutTransaction { db in
                    try db.execute(sql: "VACUUM")
                    try Self.validate(db)
                    try db.execute(sql: "PRAGMA wal_checkpoint(TRUNCATE)")
                }
                try copy.close()
                let size = try path.resourceValues(forKeys: [.fileSizeKey]).fileSize
                guard let size, size <= Archive.limit else { throw LibraryError.exceedsLimit }
                let data = try Archive.pack(Data(contentsOf: path,options: .mappedIfSafe))
                try data.write(to: url, options: .atomic)
            }
        }
    }

    private static func schema(_ db: Database) throws -> [Row] {
        try Row.fetchAll(db, sql: "SELECT type,name,tbl_name,sql FROM sqlite_schema ORDER BY type,name")
    }

    // Compare with a pristine copy of each supported migration prefix before executing
    // any migration, trigger, FTS control statement or view against an untrusted file.
    private static func checkSchema(_ copy: DatabaseQueue) throws {
        let fresh = try DatabaseQueue()
        let migrator = Schema.migrator
        let actual = try copy.read(Self.schema)
        for (id,_) in Schema.migrations {
            try migrator.migrate(fresh, upTo: id)
            if try fresh.read(Self.schema) == actual {
                let expected = try fresh.read(migrator.appliedMigrations)
                guard try copy.read(migrator.appliedMigrations) == expected else { throw LibraryError.invalidBackup }
                try copy.read(Self.validate)
                return
            }
        }
        throw LibraryError.invalidBackup
    }

    private static func checkData(_ db: Database) throws {
        let tables = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'search_fts%'
            """)
        for table in tables {
            // SQLite affinity alone does not enforce decoded Swift value types.
            let conditions = try db.columns(in: table).compactMap { field -> String? in
                guard ["TEXT","INTEGER","REAL"].contains(field.type) else { return nil }
                let key = field.name.quotedDatabaseIdentifier
                let type = field.type.lowercased()
                let bad = "typeof(\(key))!='\(type)'"
                return field.isNotNull || field.name == "id" ? bad : "(\(key) IS NOT NULL AND \(bad))"
            }
            if !conditions.isEmpty {
                let sql = "SELECT 1 FROM \(table.quotedDatabaseIdentifier) WHERE " + conditions.joined(separator: " OR ") + " LIMIT 1"
                guard try Row.fetchOne(db,sql:sql) == nil else { throw LibraryError.invalidBackup }
            }
        }
        guard try Row.fetchOne(db, sql: """
            SELECT 1 FROM source_intervals WHERE id IN ('','.','..') OR instr(id,'/') OR instr(id,char(0))
            UNION ALL SELECT 1 FROM transcript_units u JOIN source_intervals a ON a.id=u.source_id
                JOIN segments g ON g.id=u.segment_id
                WHERE u.start_ns<a.start_ns OR u.end_ns>a.end_ns OR u.start_ns<g.start_ns
                    OR u.start_ns>=g.end_ns OR u.source_id IN (SELECT source_id FROM thought_sources)
            UNION ALL SELECT 1 FROM thought_sources t JOIN source_intervals a ON t.source_id=a.id WHERE a.kind!='mic'
            LIMIT 1
            """) == nil else { throw LibraryError.invalidBackup }
    }

    /// Call only after confirming replacement. All mutation before SQLite's atomic
    /// backup commit targets a disposable staging copy.
    public func restore(from url: URL) throws {
        try maintenance.withLock { _ in
            try staged { path in
                try Archive.unpack(from: url).write(to: path, options: .withoutOverwriting)
                let copy = try DatabaseQueue(path: path.path)
                try Self.checkSchema(copy)
                try Schema.migrator.migrate(copy)
                try copy.write { db in
                    try Self.checkData(db)
                    try Self.scrub(db)
                }
                try replay(on: copy)
                try copy.write { db in
                    try Self.rebuild(db)
                    try Self.validate(db)
                    try db.execute(sql: "INSERT INTO search_fts(search_fts,rank) VALUES('integrity-check',1)")
                }
                try pool.barrierWriteWithoutTransaction { live in
                    guard try Row.fetchOne(live, sql: """
                        SELECT 1 FROM sessions WHERE state IN ('recording','paused','finalizing') LIMIT 1
                        """) == nil else { throw LibraryError.invalidState }
                    try copy.read { try $0.backup(to: live) }
                }
            }
        }
    }
}
