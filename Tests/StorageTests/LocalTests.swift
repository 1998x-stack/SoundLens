#if LOCAL_ONLY
import Foundation
import GRDB
import Synchronization
@testable import Storage

// Observe Foundation URL loads without claiming any user network activity.
private final class Counter: URLProtocol, @unchecked Sendable {
    static let count = Atomic<Int>(0)
    override class func canInit(with request: URLRequest) -> Bool {
        if let scheme = request.url?.scheme, ["http","https"].contains(scheme) {
            count.wrappingAdd(1, ordering: .relaxed)
        }
        return false
    }
}

private struct Document: Decodable {
    struct Line: Decodable {
        let id, kind: String
        let source, speaker: String?
    }
    let timeline: [Line]
}

private enum Check: Error { case failed }

private func report(_ id: String, _ values: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: ["test":id,"observed":values], options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
}

@main private enum Local {
    static func main() {
        do { try run() } catch { exit(1) }
    }

    static func run() throws {
        alarm(40)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        guard URLProtocol.registerClass(Counter.self) else { throw Check.failed }
        defer { URLProtocol.unregisterClass(Counter.self) }
        let db = try Library(root: root)
        var expected = Set<String>()
        for id in ["lesson","meeting"] {
            try db.begin(session: id, segment: id+"-g", retain: false)
            let source = id + "-audio"
            try db.openSource(session: id, source: source, epoch: 1, kind: "external", at: 0, thought: false)
            let unit = try db.append(session: id, source: source, event: "first", start: 1, end: 2,
                                     text: id == "lesson" ? "marble SQLite" : "marble journal")
            expected.insert(unit)
            try db.closeSource(source: source, at: 3)
            if id == "lesson" {
                try db.openSource(session: id, source: "thought", epoch: 2, kind: "mic", at: 4, thought: true)
                try db.append(session: id, source: "thought", event: "t", start: 4, end: 5, text: "SQLite recall")
                guard let job = try db.beginAnalysis(session: id, id: unit, provider: "https://example.invalid",
                    model: "fixture", thoughts: false) else { throw Check.failed }
                try db.commitAnalysis(job, refined: nil, items: ["marble SQLite"])
            }
            try db.finish(session: id, at: 6, incomplete: false)
        }
        try db.revokeAnalysis()
        let opened = try Library(root: root)
        let annotations = try opened.pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM speaker_annotations") }
        let grants = try opened.pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM consent_grants WHERE revoked_at IS NULL") }
        guard grants == 0, annotations == 0 else { throw Check.failed }
        let shared = try opened.search("marble")
        let groups = Set(shared.map(\.session))
        let originals = shared.filter { $0.kind == "external" }
        let prior = shared.filter { $0.kind == "knowledge" }
        guard groups.count == 2, Set(originals.map(\.id)) == expected,
              prior.count == 1, let item = prior.first, let cited = item.parent else { throw Check.failed }
        for hit in shared {
            let timeline = try opened.timeline(session: hit.session)
            guard timeline.contains(hit), timeline.contains(where: { $0.id == (hit.parent ?? hit.id) && $0.source == hit.source })
            else { throw Check.failed }
        }
        let data = try opened.export(session: "lesson", format: .json)
        let document = try JSONDecoder().decode(Document.self, from: data)
        guard let unit = document.timeline.first(where: { $0.id == cited }),
              unit.kind == "external", unit.source == "lesson-audio", unit.speaker == nil else { throw Check.failed }
        let query = try opened.search("SQLite")
        let counts = ["external","thought","knowledge"].map { kind in query.filter { $0.kind == kind }.count }
        let requests = Counter.count.load(ordering: .acquiring)
        guard counts == [1,1,1], requests == 0 else { throw Check.failed }
        try report("T-S03-2", ["speaker": NSNull(), "source": unit.kind, "inventedIdentity": unit.speaker != nil])
        try report("T-K04-1", ["sessionCount":groups.count,"priorAIVisible":prior.count == 1,"remoteCalls":requests])
        try report("T-U06-2", ["rawHits":counts[0],"thoughtHits":counts[1],"priorAIHits":counts[2],"inferenceCalls":requests])
        print("resolved=\(expected.count) sessions=\(groups.count) network=\(requests)")
    }
}
#endif
