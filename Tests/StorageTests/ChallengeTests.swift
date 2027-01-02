import Foundation
import GRDB
import Testing
@testable import Storage

/// Labels derive from the fixture's event ID, never from the returned hits.
/// Measure lexical limitations explicitly, including the cost of short-Han fallback.
struct ChallengeTests {
    @Test func retrievalChallenge() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Library(root: root)
        let topics = ["Swift","SQLite","Linux","Metal","Python","GPU","CPU","Rust","Unicode","HTTP"]
        let actions = [("latency","delay","延迟"),("backup","snapshot","备份"),
                       ("memory","RAM","内存"),("failure","fault","故障")]
        let codes = Array("甲乙丙丁戊己庚辛壬癸春夏秋冬风雨雷电花草树木江河湖海日月星辰东南西北红黄蓝绿黑白")
        struct Query {
            let category, text: String
            let relevant: Set<String>
        }
        var queries = [Query]()
        var docs = [(String,String)]()
        for (i, topic) in topics.enumerated() {
            for (j, action) in actions.enumerated() {
                let (name, synonym, han) = action
                let code = String(codes[i * actions.count + j])
                let ids = (0..<5).map { "hit-\(i)-\(j)-\($0)" }
                for (k, id) in ids.enumerated() {
                    docs.append((id, "\(topic) \(name) 分析 \(han) \(code)组 review \(k)"))
                }
                // Negated, historical and unrelated topic matches are non-relevant.
                for k in 0..<20 {
                    docs.append(("d-\(i)-\(j)-\(k)", k.isMultiple(of: 2)
                        ? "\(topic) archive unrelated \(han) \(k)" : "old \(name) excluded \(k)"))
                }
                docs.append(("neg-\(i)-\(j)", "\(topic) no \(name) review"))
                for (category, text) in [("ambiguous",topic),("paraphrase","\(topic) \(synonym)"),
                    ("mixed","\(topic) \(han)"),("shortHan",code),
                    ("distractors","\(topic) \(name) review"),("noAnswer","\(topic) \(han) unlistedqz")] {
                    // An ambiguous request for a topic accepts all four positive topic groups.
                    if category == "ambiguous" && j != 0 { continue }
                    let gold = category == "ambiguous"
                        ? actions.indices.flatMap { n in (0..<5).map { "hit-\(i)-\(n)-\($0)" } } : ids
                    queries.append(Query(category: category, text: text,
                                         relevant: category == "noAnswer" ? [] : Set(gold)))
                }
            }
        }
        try store.begin(session: "s", segment: "g", retain: false)
        try store.openSource(session: "s", source: "a", epoch: 1, kind: "external", at: 0, thought: false)
        try store.pool.write { db in
            for (i, doc) in docs.enumerated() {
                try db.execute(sql: "INSERT INTO transcript_units VALUES(?,'s','g','a',?,?,?,?)",
                               arguments: [doc.0,doc.0,i,i+1,doc.1])
                try Library.index(db, id: doc.0, kind: "unit", text: doc.1)
            }
        }
        try store.finish(session: "s", at: Int64(docs.count), incomplete: false)
        #expect(Set(queries.map(\.text)).count == 210)
        var baseline = [String:[String]]()
        var seed: UInt64 = 911
        for trial in ["reopen","warm","rebuild"] {
            if trial == "rebuild" { try store.rebuildIndex() }
            let db = trial == "reopen" ? try Library(root: root) : store
            for i in stride(from: queries.count-1, through: 1, by: -1) {
                seed = seed &* 6364136223846793005 &+ 1
                queries.swapAt(i, Int((seed >> 16) % UInt64(i+1)))
            }
            var times = [String:[Double]](), scores = [String:[[Double]]]()
            for q in queries {
                let start = DispatchTime.now().uptimeNanoseconds
                let hits = try db.search(q.text, limit: 10).map(\.id)
                times[q.category, default: []].append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
                if let old = baseline[q.text] { #expect(hits == old) } else { baseline[q.text] = hits }
                #expect(Set(hits).count == hits.count && hits.count <= 10)
                if q.relevant.isEmpty {
                    #expect(hits.isEmpty)
                    scores[q.category, default: []].append([hits.isEmpty ? 1 : 0])
                } else {
                    let relevant = hits.indices.filter { q.relevant.contains(hits[$0]) }
                    let discount = { (i: Int) in 1.0 / log2(Double(i+2)) }
                    let ideal = (0..<min(q.relevant.count,10)).map(discount).reduce(0,+)
                    scores[q.category, default: []].append([
                        Double(relevant.count)/Double(q.relevant.count),
                        Double(relevant.filter { $0 < 5 }.count)/5,
                        relevant.first.map { 1.0/Double($0+1) } ?? 0,
                        relevant.map(discount).reduce(0,+)/ideal])
                }
            }
            for category in scores.keys.sorted() {
                let ms = times[category]!.sorted(), rows = scores[category]!
                let names = category == "noAnswer" ? ["abstention"] : ["Recall@10","P@5","MRR","nDCG@10"]
                var result: [String:Any] = ["benchmark":"synthetic challenge","trial":trial,"seed":911,
                    "category":category,"documents":docs.count,"queries":ms.count,"p95MS":ms[Int(ceil(Double(ms.count)*0.95))-1]]
                for (i, label) in names.enumerated() {
                    result[label] = rows.reduce(0) { $0 + $1[i] } / Double(rows.count)
                }
                print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
            }
        }
    }
}
