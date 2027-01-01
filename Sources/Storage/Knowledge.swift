import Foundation
import GRDB

private struct Citation: FetchableRecord, Decodable {
    let unit, revision, thought: String?
}

extension Library {
    /// Save a local note without making a provider request. A citation to a
    /// transcript revision must name its immutable Apple unit as well.
    @discardableResult
    public func saveKnowledge(session: String, sourceID: String, revisionID: String? = nil,
                              text: String) throws -> String {
        try pool.write { db in
            let kinds = try String.fetchAll(db, sql: """
                SELECT 'unit' FROM transcript_units WHERE session_id=? AND id=?
                UNION ALL SELECT 'thought' FROM personal_thoughts WHERE session_id=? AND id=?
                """, arguments: [session,sourceID,session,sourceID])
            guard kinds.count == 1 else { throw LibraryError.invalidEvent }
            let thought = kinds[0] == "thought"
            let source = Citation(unit: thought ? nil : sourceID, revision: revisionID, thought: thought ? sourceID : nil)
            let id = UUID().uuidString
            try db.execute(sql: "INSERT INTO knowledge_items VALUES(?,'note',?)",
                           arguments: [id,Int64(Date().timeIntervalSince1970)])
            _ = try Self.writeNote(db, session: session, id: id, version: 1, text: text, citations: [source])
            return id
        }
    }

    /// Compare the viewed revision under the writer lock. Conflicts preserve
    /// both the caller's draft and the previous author's committed revision.
    @discardableResult
    public func reviseKnowledge(session: String, id: String, expectedRevision: String, text: String) throws -> String {
        try pool.write { db in
            guard let previous = try Row.fetchOne(db, sql: """
                SELECT id,version FROM knowledge_revisions WHERE item_id=? ORDER BY version DESC LIMIT 1
                """, arguments: [id]), previous["id"] == expectedRevision else { throw LibraryError.invalidState }
            let version: Int64 = previous["version"]
            guard version < Int64.max else { throw LibraryError.exceedsLimit }
            let sources = try Citation.fetchAll(db, sql: """
                SELECT unit_id unit,revision_id revision,thought_id thought
                FROM source_references WHERE knowledge_revision_id=? ORDER BY id LIMIT 33
                """, arguments: [expectedRevision])
            return try Self.writeNote(db, session: session, id: id, version: version + 1,
                                      text: text, citations: sources)
        }
    }

    private static func writeNote(_ db: Database, session: String, id: String, version: Int64,
                                  text: String, citations: [Citation]) throws -> String {
        guard text.utf8.count <= 24_000, citations.count <= 32 else { throw LibraryError.exceedsLimit }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !text.utf8.contains(0),
              !citations.isEmpty else { throw LibraryError.invalidEvent }
        let revision = UUID().uuidString
        try db.execute(sql: "INSERT INTO knowledge_revisions VALUES(?,?,?,?,NULL,'user-v1',NULL)",
                       arguments: [revision,id,version,text])
        for source in citations {
            // Validate every source, including additional references from a restored library.
            let valid = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (
                    SELECT 1 FROM transcript_units u WHERE u.id=? AND u.session_id=? AND
                    (? IS NULL OR EXISTS(SELECT 1 FROM transcript_revisions r WHERE r.id=? AND r.unit_id=u.id))
                    UNION ALL SELECT 1 FROM personal_thoughts WHERE id=? AND session_id=? AND ? IS NULL
                )
                """, arguments: [source.unit,session,source.revision,source.revision,source.thought,session,source.revision])
            guard valid == true else { throw LibraryError.invalidEvent }
            try db.execute(sql: "INSERT INTO source_references VALUES(?,?,?,?,?)",
                           arguments: [UUID().uuidString,revision,source.unit,source.revision,source.thought])
        }
        try index(db, id: id, kind: "knowledge", text: text, revision: revision)
        return revision
    }
}
