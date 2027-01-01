import Foundation
import GRDB
import NaturalLanguage

extension Library {
    static let tokenizer = "NLTokenizer.word.width-case-nfc.v1"

    static func terms(_ text: String) -> [String] {
        let folded = text.folding(options: [.widthInsensitive, .caseInsensitive],
                                    locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
        let words = NLTokenizer(unit: .word)
        words.string = folded
        return words.tokens(for: folded.startIndex..<folded.endIndex).map { String(folded[$0]) }
    }

    static func index(_ db: Database, id: String, kind: String, text: String, revision: String? = nil) throws {
        let body = terms(text).joined(separator: " ")
        try db.execute(sql: """
            INSERT INTO search_documents(entity_id,kind,revision,title,body,tokenizer_version)
            VALUES(?,?,?,'',?,?)
            ON CONFLICT(entity_id,kind) DO UPDATE SET
                revision=excluded.revision,body=excluded.body,tokenizer_version=excluded.tokenizer_version
            """, arguments: [id,kind,revision ?? id,body,tokenizer])
    }

    static func rebuild(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM search_documents")
        let rows = try Row.fetchCursor(db, sql: """
            SELECT id,projection,text,revision FROM timeline
            WHERE projection IS NOT NULL ORDER BY version
            """)
        while let row = try rows.next() {
            try index(db, id: row["id"], kind: row["projection"], text: row["text"], revision: row["revision"])
        }
        try db.execute(sql: "INSERT INTO search_fts(search_fts) VALUES('rebuild')")
    }

    public func rebuildIndex() throws { try pool.write(Self.rebuild) }

    public func timeline(session: String) throws -> [Entry] {
        try pool.read { db in
            try Entry.fetchAll(db, sql: """
                SELECT * FROM timeline WHERE session=?
                ORDER BY start, CASE kind WHEN 'segment' THEN 0 WHEN 'revision' THEN 2 WHEN 'knowledge' THEN 3 ELSE 1 END,
                         version,id
                """, arguments: [session])
        }
    }

    public func search(_ query: String, session: String? = nil, limit: Int = 100) throws -> [Entry] {
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 2048, limit > 0 else { return [] }
        let tokens = Self.terms(raw)
        guard !tokens.isEmpty, tokens.count <= 64 else { return [] }
        let expression = tokens.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            .joined(separator: " AND ")
        let cap = min(500,limit)
        return try pool.read { db in
            // Keep MATCH and bm25 in the same query. Rank only the selected scope.
            var entries = try Entry.fetchAll(db, sql: """
                SELECT t.*,bm25(search_fts) score FROM search_fts
                JOIN search_documents d ON d.rowid=search_fts.rowid
                JOIN timeline t ON t.id=d.entity_id AND t.projection=d.kind AND t.revision=d.revision
                WHERE search_fts MATCH ? AND d.tokenizer_version=? AND (? IS NULL OR t.session=?)
                ORDER BY score,t.id LIMIT ?
                """, arguments: [expression, Self.tokenizer,session,session,cap])
            // A standalone Han character can occur inside an indexed word. Supplement
            // ranked matches with literal hits in a bounded candidate set only.
            if entries.count < cap, raw.count <= 2, raw.unicodeScalars.allSatisfy({ $0.properties.isIdeographic }) {
                let literal = try Entry.fetchAll(db, sql: """
                    SELECT t.* FROM (
                        SELECT entity_id,kind,revision FROM search_documents ORDER BY rowid DESC LIMIT 4096
                    ) d JOIN timeline t ON t.id=d.entity_id AND t.projection=d.kind AND t.revision=d.revision
                    WHERE (? IS NULL OR t.session=?) AND instr(t.text,?)>0 ORDER BY t.id LIMIT ?
                    """, arguments: [session,session,raw,cap])
                let seen = Set(entries.map(\.id))
                entries += literal.filter { !seen.contains($0.id) }.prefix(cap - entries.count)
            }
            return entries
        }
    }
}
