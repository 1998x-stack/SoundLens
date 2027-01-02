import Foundation
import GRDB
import Testing
@testable import Storage

private func output(_ test: String, _ observed: [String:Any], _ details: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject:["test":test,"observed":observed,"details":details],
                                           options:.sortedKeys)
    print(String(decoding:data, as:UTF8.self))
}

struct RankTests {
    @Test func canonicalThreeDocuments() throws {
        let root = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try Library(root:root)
        try db.begin(session:"s",segment:"g",retain:false)
        try db.openSource(session:"s",source:"a",epoch:1,kind:"external",at:0,thought:false)
        try db.pool.write { write in
            for (t,id) in ["A","B","C"].enumerated() {
                let text = id == "C" ? "unrelated" : "swift"
                try write.execute(sql:"INSERT INTO transcript_units VALUES(?,'s','g','a',?,?,?,?)",
                                  arguments:[id,id,t,t+1,text])
                try Library.index(write,id:id,kind:"unit",text:text)
            }
        }
        let first = try db.search("swift").map(\.id)
        let second = try db.search("swift").map(\.id)
        let rank = try db.pool.read { read in
            try Double.fetchAll(read,sql:"""
                SELECT bm25(search_fts) AS score FROM search_fts
                JOIN search_documents d ON d.rowid=search_fts.rowid
                WHERE search_fts MATCH ? ORDER BY score,d.entity_id
                """,arguments:["swift"])
        }
        try #require(first == ["A","B"] && first == second && rank.count == 2 && rank == rank.sorted())
        try output("T-K03-2",["rankedIDs":first,"ascendingScores":rank==rank.sorted(),
                               "repeatStable":first==second],["scores":rank])
        let raw = "ＳＱＬ 中 \"OR\""
        let id = try db.append(session:"s",source:"a",event:"mixed",start:3,end:4,text:raw)
        try db.finish(session:"s",at:4,incomplete:false)
        try db.rebuildIndex()
        let opened = try Library(root:root)
        let body = try opened.pool.read { read in
            try String.fetchOne(read,sql:"SELECT body FROM search_documents WHERE entity_id=?",arguments:[id])
        }
        let tokens = Library.terms("sql 中 \"or\"")
        let diff = tokens.joined(separator:" ") == body ? 0 : 1
        let matches = try opened.search(raw).map(\.id)
        let operators = try opened.search("swift OR unrelated").map(\.id)
        let punctuation = try opened.search("\"\"()").map(\.id)
        let short = try opened.search("中").map(\.id)
        try #require(diff == 0 && matches == [id] && short == matches && operators.isEmpty && punctuation.isEmpty)
        try output("T-K03-3",["normalizationDifferences":diff,"matchSyntaxErrors":0,
                               "operatorInjection":!operators.isEmpty],
                   ["indexed":body ?? "", "query":tokens,"quotedMatches":matches.count,
                    "operatorMatches":operators.count,"shortMatches":short.count])
    }
}
