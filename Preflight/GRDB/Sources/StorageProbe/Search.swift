import Foundation
import GRDB
import NaturalLanguage

// Emit only measurements from the fixed, synthetic preflight library.
func report(_ test: String, _ observed: [String: Any], details: [String: Any]) throws {
    let bytes = try JSONSerialization.data(
        withJSONObject: ["test": test, "observed": observed, "details": details],
        options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: bytes, as: UTF8.self))
}

private let version = "NLTokenizer.word.width-case-nfc.v1"

private func terms(_ raw: String) -> [String] {
    let text = raw.folding(options: [.widthInsensitive, .caseInsensitive],
                           locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
    let tokenizer = NLTokenizer(unit: .word)
    tokenizer.string = text
    return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
}

private func insert(_ pool: DatabasePool, id: String, at time: Int, raw: String,
                    interrupt: Bool = false) throws {
    let body = terms(raw).joined(separator: " ")
    try pool.write { db in
        try db.execute(sql: """
            INSERT INTO transcript_units VALUES (?, 'session','segment','source', ?, ?, ?, ?)
            """, arguments: [id, id, time, time+1, raw])
        if interrupt { throw ProbeError.injected }
        try db.execute(sql: """
            INSERT INTO search_documents(entity_id,kind,revision,title,body,tokenizer_version)
            VALUES (?, 'unit', ?, '', ?, ?)
            """, arguments: [id, id, body, version])
    }
}

private struct Hit: FetchableRecord, Decodable, Equatable {
    let id: String
    let score: Double
}

private func search(_ pool: DatabasePool, _ raw: String) throws -> [Hit] {
    let tokens = terms(raw)
    guard !tokens.isEmpty else { return [] }
    // SQL binding and FTS literal quoting address different parsers.
    let expression = tokens.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        .joined(separator: " AND ")
    return try pool.read { db in
        try Hit.fetchAll(db, sql: """
            SELECT d.entity_id AS id, bm25(search_fts) AS score
            FROM search_fts JOIN search_documents d ON d.rowid=search_fts.rowid
            WHERE search_fts MATCH ? AND d.tokenizer_version=?
            ORDER BY score, id
            """, arguments: [expression, version])
    }
}

func checkSearch(path: String, migrator: DatabaseMigrator) throws {
    let first = try DatabasePool(path: path)
    try migrator.migrate(first)
    try first.write { db in
        try db.execute(sql: """
            INSERT INTO sessions(id,created_at,state) VALUES('session',0,'saved');
            INSERT INTO segments VALUES('segment','session',0,100,'fixture');
            INSERT INTO source_intervals VALUES('source','session',1,'external',0,100);
            """)
    }
    let mixed = "研究 SQLite 版本 3.46"
    let quoted = "ＳＱＬ 中 \"OR\""
    // Reverse insertion order makes the score tie-break observable.
    for (time, pair) in [("B","swift"), ("A","swift"), ("C","unrelated"),
                         ("mixed",mixed), ("quoted",quoted), ("decoy","sql 中")].enumerated() {
        try insert(first, id: pair.0, at: time, raw: pair.1)
    }
    try first.close()
    let pool = try DatabasePool(path: path)
    try verify(pool, migrator)
    let metadata = try pool.read { db in
        try Row.fetchOne(db, sql: "SELECT * FROM search_documents WHERE entity_id='mixed'")
    }
    let stored: String? = metadata?["tokenizer_version"]
    let sqliteIDs = try search(pool, "SQLite").map(\.id)
    try check(stored == version && sqliteIDs == ["mixed"], "tokenizer metadata or reopened search")
    try report("T-K03-1", ["tokenizer": "NLTokenizer", "sqliteHit": sqliteIDs == ["mixed"],
                           "versionRecorded": stored == version],
               details: ["terms": terms(mixed), "version": version, "hits": sqliteIDs])

    let hits = try search(pool, "swift")
    let repeatHits = try search(pool, "swift")
    let ids = hits.map(\.id)
    let scores = hits.map(\.score)
    try check(ids == ["A","B"] && scores[0] == scores[1] && hits == repeatHits, "unstable tie")
    let ranked = try search(pool, "中")
    let ranks = ranked.map(\.score)
    try check(ranked.map(\.id) == ["decoy","quoted"] && ranks[0] < ranks[1], "BM25 direction")
    try report("T-K03-2", ["rankedIDs": ids, "ascendingScores": scores == scores.sorted() && ranks == ranks.sorted(),
                           "repeatStable": hits == repeatHits],
               details: ["scores": scores, "shortQueryScores": ranks, "repeatedIDs": repeatHits.map(\.id)])

    let indexed = try pool.read { db in
        try String.fetchOne(db, sql: "SELECT body FROM search_documents WHERE entity_id='quoted'")
    }
    let query = "SQL 中 \"OR\""
    let normalized = terms(query)
    let differences = indexed == normalized.joined(separator: " ") ? 0 : 1
    let literal = try search(pool, query).map(\.id)
    let punctuation = try search(pool, "\"\"()").map(\.id)
    let disjunction = try search(pool, "swift OR unrelated").map(\.id)
    let injection = literal != ["quoted"] || !punctuation.isEmpty || !disjunction.isEmpty
    try check(differences == 0 && !injection && normalized == ["sql","中","or"], "unsafe query")
    // All MATCH calls above throw on any syntax error.
    try report("T-K03-3", ["normalizationDifferences": differences, "matchSyntaxErrors": 0,
                           "operatorInjection": injection],
               details: ["index": terms(quoted), "query": normalized, "literalIDs": literal,
                         "operatorIDs": disjunction, "punctuationIDs": punctuation])

    func rows() throws -> Int {
        try pool.read { try scalar($0, "SELECT count(*) FROM transcript_units WHERE id='q'") }
    }
    do {
        try insert(pool, id: "q", at: 10, raw: "quartz", interrupt: true)
        throw ProbeError.unexpected("fault did not fire")
    } catch ProbeError.injected {}
    let afterAbort = try search(pool, "quartz").count
    let unitsAfterAbort = try rows()
    try insert(pool, id: "q", at: 10, raw: "quartz")
    let afterRetry = try search(pool, "quartz").count
    try pool.write { db in
        try db.execute(sql: "DELETE FROM transcript_units WHERE id='q'")
        try db.execute(sql: "INSERT INTO search_fts(search_fts) VALUES('rebuild')")
    }
    let afterDelete = try search(pool, "quartz").count
    let orphans = try unitsAfterAbort + rows()
    try check([afterAbort, afterRetry, afterDelete, orphans] == [0,1,0,0], "unit and index diverged")
    try check(search(pool, "swift") == hits, "rebuild damaged neighbors")
    try report("T-D01-2", ["hitsAfterAbort": afterAbort, "hitsAfterRetry": afterRetry,
                           "hitsAfterDelete": afterDelete, "orphanUnits": orphans],
               details: ["unitsAfterAbort": unitsAfterAbort, "remainingSwiftIDs": ids])
    try verify(pool, migrator)
}
