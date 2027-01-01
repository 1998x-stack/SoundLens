import Foundation
import GRDB
import Testing
@testable import Storage

private let second: Int64 = 1_000_000_000

private struct Export: Decodable {
    struct Reference: Decodable {
        let knowledgeRevision, source: String
        let revision: String?
    }
    let timeline: [Entry]
    let citations: [Reference]
}

private func fixture(_ body: (Library, String, String) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = try Library(root: dir)
    try db.begin(session: "s", segment: "g", retain: false)
    try db.openSource(session: "s", source: "external-1", epoch: 1, kind: "external", at: 0, thought: false)
    let u = try db.append(session: "s", source: "external-1", event: "first",
                          start: second, end: 2 * second, text: "The temperature is 20 degrees")
    let v = try db.append(session: "s", source: "external-1", event: "second",
                          start: 3 * second, end: 4 * second, text: "The balance is positive")
    try db.closeSource(source: "external-1", at: 5 * second)
    try body(db,u,v)
}

private func report(_ test: String, _ values: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: ["test":test, "observed":values], options: .sortedKeys)
    print(String(decoding: data, as: UTF8.self))
}

@Suite(.serialized)
struct ProvenanceTests {
    @Test func stableItemsAndLatestProjection() throws {
        try fixture { store,u,v in
            try store.finish(session: "s", at: 5 * second, incomplete: false)
            let a = try store.saveKnowledge(session: "s", sourceID: u, text: "Thermometer measured 19")
            let b = try store.saveKnowledge(session: "s", sourceID: v, text: "Solvency confirmed")
            let seen = try #require(try store.search("Thermometer").first)
            let updated = try store.reviseKnowledge(session: "s", id: a, expectedRevision: seen.revision,
                                                     text: "Corrected value is 20")
            #expect(updated != seen.revision)
            #expect(throws: LibraryError.self) {
                try store.reviseKnowledge(session: "s", id: a, expectedRevision: seen.revision, text: "stale")
            }
            #expect(throws: LibraryError.self) {
                try store.reviseKnowledge(session: "other", id: a, expectedRevision: updated, text: "forbidden")
            }
            let db = try Library(root: store.root)
            let rows = try db.timeline(session: "s").filter { $0.kind == "knowledge" }
            let ids = Set(rows.map(\.id))
            let first = rows.filter { $0.id == a }
            let other = rows.filter { $0.id == b }
            #expect(ids == [a,b] && a != b)
            #expect(first.map(\.version) == [1,2])
            #expect(first.allSatisfy { $0.parent == u })
            #expect(other.count == 1 && other.first?.parent == v)
            #expect(try db.search("Thermometer").isEmpty)
            try db.rebuildIndex()
            #expect(try db.search("Thermometer").isEmpty)
            let hits = try db.search("Corrected") + db.search("Solvency")
            let distinct = Set(hits.map(\.id))
            #expect(distinct == ids && hits.count == 2 && hits.first?.revision == updated)
            try report("T-K02-1", ["itemIDs":ids.count,"firstVersions":first.count,
                                   "secondVersions":other.count,"searchableItems":distinct.count])
            try db.forget(session: "s", includingThoughts: true)
            #expect(try db.search("Corrected").isEmpty)
            #expect(try db.pool.read { try Int.fetchOne($0,sql: "SELECT count(*) FROM knowledge_revisions") } == 0)
        }
    }

    @Test func roundTripIDsAndRevisionScope() throws {
        try fixture { db,u,v in
            try db.finish(session: "s", at: 5 * second, incomplete: false)
            let current = try #require(try db.beginAnalysis(session: "s", id: u, provider: "https://example.invalid",
                                                          model: "fixture", thoughts: false))
            try db.commitAnalysis(current, refined: "The temperature is 20 degrees.", items: [])
            let original = try db.timeline(session: "s")
            let derived = original.first { $0.kind == "revision" }
            let revision = try #require(derived)
            let item = try db.saveKnowledge(session: "s", sourceID: u, revisionID: revision.id, text: "Thermal")
            var mismatches = 0
            do {
                try db.saveKnowledge(session: "s", sourceID: v, revisionID: revision.id, text: "forbidden")
                mismatches += 1
            } catch LibraryError.invalidEvent {}
            let resolved = try db.search("Thermal").filter { $0.id == item && $0.parent == revision.id && revision.parent == u }
            let accepted = try db.timeline(session: "s").filter { $0.kind == "knowledge" }
            #expect(resolved.count == 1 && accepted.count == 1 && mismatches == 0)
            #expect(try db.search("forbidden").isEmpty)
            try report("T-K02-2", ["accepted":accepted.count, "resolved":resolved.count, "mismatchesAccepted":mismatches])
            try db.saveKnowledge(session: "s", sourceID: v, text: "Balance")
            let reopened = try Library(root: db.root)
            let data = try reopened.export(session: "s", format: .json)
            let file = try JSONDecoder().decode(Export.self, from: data)
            let units = original.filter { $0.kind == "external" }
            let exported = file.timeline.filter { $0.kind == "external" }
            let changedIDs = Set(units.map(\.id)).symmetricDifference(exported.map(\.id)).count
            let changedTimes = units.filter { raw in
                !exported.contains { $0.id == raw.id && $0.start == raw.start && $0.end == raw.end && $0.source == raw.source }
            }.count
            let sources = file.citations.filter { ref in
                let item = file.timeline.first { $0.kind == "knowledge" && $0.revision == ref.knowledgeRevision }
                guard let raw = exported.first(where: { $0.id == ref.source }),
                      item?.start == raw.start, item?.end == raw.end, item?.source == raw.source else { return false }
                if let id = ref.revision {
                    return file.timeline.contains { $0.id == id && $0.kind == "revision" && $0.parent == raw.id }
                }
                return item?.parent == raw.id
            }
            #expect(changedIDs == 0 && changedTimes == 0 && sources.count == 2)
            #expect(Set(sources.map(\.source)) == [u,v])
            try report("T-P01-2", ["changedIDs":changedIDs,"changedTimes":changedTimes,"resolved":sources.count])
        }
    }

    @Test func lateFinalAndCrossingCandidate() throws {
        try fixture { db,_,_ in
            try db.openSource(session: "s", source: "mic-2", epoch: 2, kind: "mic", at: 5 * second, thought: false)
            #expect(throws: LibraryError.self) {
                try db.append(session: "s", source: "external-1", event: "late", start: 4 * second,
                              end: 5 * second, text: "late")
            }
            var accepted = false
            do {
                try db.append(session: "s", source: "mic-2", event: "cross", start: 4 * second,
                              end: 6 * second, text: "cross")
                accepted = true
            } catch let error as DatabaseError { #expect(error.resultCode == .SQLITE_CONSTRAINT) }
            try db.append(session: "s", source: "mic-2", event: "current", start: 5 * second,
                          end: 6 * second, text: "current")
            try db.finish(session: "s", at: 6 * second, incomplete: false)
            let rows = try db.timeline(session: "s").filter { $0.source == "mic-2" }
            let oldInMic = rows.contains { $0.text == "late" }
            #expect(rows.map(\.text) == ["current"] && !accepted && !oldInMic)
            try report("T-S02-2", ["oldFinalInMic":oldInMic,"crossEpochAccepted":accepted])
        }
    }
}
