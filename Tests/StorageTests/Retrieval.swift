import Foundation
import GRDB
import Testing
@testable import Storage

/// Programmatically labeled lexical retrieval. Exact topic + subject pairs
/// isolate indexing/ranking faults. This is not a human relevance judgment.
extension StorageTests {
    @Test func syntheticRetrieval() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let library = try Library(root:root)
        let topics = ["Swift","研究","数据","音频","Python","Linux","Metal","SQLite","模型","Disk",
                      "Future","软件","工具","Design","语言","健康","系统","History","课堂","开发"]
        let subjects = ["filter","事件","版本","cache","计算","语音","storage","delay","测试","replay"]
        let queries = topics.flatMap { topic in subjects.map { topic + " " + $0 } }
        let relevant = 5
        var seed: UInt64 = 42
        func shuffle(_ order: inout [Int]) {
            for n in stride(from:order.count-1, through:1, by:-1) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                order.swapAt(n, Int((seed >> 16) % UInt64(n+1)))
            }
        }
        var order = Array(queries.indices)
        shuffle(&order)
        try library.begin(session:"s",segment:"g",retain:false)
        try library.openSource(session:"s",source:"a",epoch:1,kind:"external",at:0,thought:false)
        // Fixed IDs remove random tie ordering. Use the production tokenizer and projection.
        try library.pool.write { db in
            for (i,q) in order.enumerated() {
                for offset in 0..<relevant {
                    let id = "doc-\(q)-\(offset)"
                    let text = queries[q] + " lecture " + String(offset)
                    let t = i*relevant + offset
                    try db.execute(sql: """
                        INSERT INTO transcript_units VALUES(?,'s','g','a',?,?,?,?)
                        """, arguments: [id,id,t,t+1,text])
                    try Library.index(db,id:id,kind:"unit",text:text)
                }
            }
        }
        try library.finish(session:"s",at:Int64(queries.count*relevant),incomplete:false)
        var baseline = [[String]](repeating: [], count: queries.count)
        for trial in 0..<3 {
            if trial == 2 { try library.rebuildIndex() }
            var recall = 0.0, precision = 0.0, rr = 0.0, ndcg = 0.0
            var times = [Double]()
            shuffle(&order)
            for q in order {
                let before = DispatchTime.now().uptimeNanoseconds
                let hits = try library.search(queries[q],limit:10).map(\.id)
                let elapsed = DispatchTime.now().uptimeNanoseconds - before
                times.append(Double(elapsed)/1e6)
                if trial == 0 { baseline[q] = hits } else { #expect(baseline[q] == hits) }
                let ranks = hits.indices.filter { hits[$0].hasPrefix("doc-\(q)-") }
                recall += Double(ranks.count)/Double(relevant)
                precision += Double(ranks.filter { $0 < 5 }.count)/5
                if let first = ranks.first { rr += 1.0/Double(first+1) }
                let discount = { (n: Int) in 1.0 / log2(2.0 + Double(n)) }
                ndcg += ranks.map(discount).reduce(0,+) / (0..<relevant).map(discount).reduce(0,+)
            }
            let n = Double(queries.count)
            times.sort()
            let metrics: [String:Any] = [
                "benchmark":"synthetic lexical pairs", "queries":queries.count, "documents":queries.count*relevant,
                "seed":42, "trial":trial+1, "rebuilt":trial == 2, "Recall@10":recall/n,
                "P@5":precision/n, "MRR":rr/n, "nDCG@10":ndcg/n,
                "medianMS":times[times.count/2], "p95MS":times[Int(ceil(n*0.95))-1]
            ]
            print(String(decoding:try JSONSerialization.data(withJSONObject:metrics,options:.sortedKeys),as:UTF8.self))
            #expect(recall == n && rr == n)
        }
    }
}
