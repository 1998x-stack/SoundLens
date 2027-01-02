import Foundation
import GRDB
import Intelligence
@testable import Storage
import Testing
@testable import SoundLens

@Test func exactSessionSeconds() {
    for value: Int64 in [0, 1, 1_234_567_890, 60_000_000_000, Int64.max] {
        #expect(SessionSeconds.nanos(SessionSeconds.string(value)) == value)
    }
    for value in ["", "1.2.3", "NaN", "-1", "1.0000000001", "9223372036.854775808", "1e2"] {
        #expect(SessionSeconds.nanos(value) == nil)
    }
}

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SOUNDLENS_RANGE_PORT"] != nil))
func boundedDispatchWorkflow() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    let ai = Assistant(library: library, preferences: preferences)
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["SOUNDLENS_RANGE_PORT"] ?? ""))
    ai.draft = Provider(mode: .local, endpoint: "http://127.0.0.1:\(port)/\(suite)", model: "range")
    func idle() async throws {
        for _ in 0..<500 where ai.busy { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!ai.busy)
    }
    let second: Int64 = 1_000_000_000
    func unit(_ source: String, _ text: String, _ start: Int64, _ end: Int64) throws -> String {
        try library.append(session: "s", source: source, event: text, start: start * second, end: end * second, text: text)
    }
    try library.begin(session: "s", segment: "A", retain: false)
    try library.openSource(session: "s", source: "original", epoch: 1, kind: "external", at: 0, thought: false)
    _ = try unit("original", "leftBoundary", 1, 3)
    let target = try unit("original", "eligible", 2, 4)
    _ = try unit("original", "rightBoundary", 3, 5)
    _ = try unit("original", "straddling", 9, 11)
    try library.switchSegment(session: "s", segment: "B", at: 10 * second)
    let manual = try unit("original", "segmentB", 11, 12)
    try library.closeSource(source: "original", at: 12 * second)
    try library.openSource(session: "s", source: "separate", epoch: 2, kind: "mic", at: 12 * second, thought: true)
    _ = try unit("separate", "thoughtCanary", 13, 15)
    try library.finish(session: "s", at: 20 * second, incomplete: false)
    let segments = try library.analysisSegments(session: "s")
    try #require(segments.map(\.id) == ["A","B"])
    let fullA = try library.analysisWindow(session: "s", segment: "A", start: 0, end: 20 * second)
    try #require(fullA.ids.count == 3 && !fullA.ids.contains(manual))
    let fullB = try library.analysisWindow(session: "s", segment: "B", start: 0, end: 20 * second)
    try #require(fullB.ids == [manual])
    ai.configure(key: nil)
    try await idle()
    let stale = try ai.review("s", segment: "A", start: 2 * second, end: 4 * second)
    ai.disable()
    try await idle()
    ai.configure(key: nil)
    try await idle()
    ai.confirm(stale, currentSession: "s")
    try #require(!ai.busy)
    let approved = try ai.review("s", segment: "A", start: 2 * second, end: 4 * second)
    try #require(approved.window.ids == [target] && !ai.thoughts)
    ai.confirm(approved, currentSession: "other")
    try #require(!ai.busy)
    for _ in 0..<2 {
        ai.confirm(approved, currentSession: "s")
        try await idle()
    }
    let claims = try library.timeline(session: "s").filter { $0.kind == "knowledge" }
    try #require(claims.count == 1 && claims[0].parent == target)
    let interval: [String:Any] = ["id":target, "start":claims[0].start, "end":claims[0].end]
    print("WINDOW " + String(decoding: try JSONSerialization.data(withJSONObject: interval), as: UTF8.self))

    // Verify the app's production Assistant on each intent notification. Trigger
    // duplicate deliveries to measure idempotency against durable source links.
    ai.analyze("s", id: manual)
    try await idle()
    let manualItems = try library.timeline(session: "s").filter { $0.kind == "knowledge" && $0.parent == manual }
    try library.begin(session: "follow", segment: "first", retain: false)
    try library.openSource(session: "follow", source: "live", epoch: 1, kind: "external", at: 0, thought: false)
    ai.thoughts = true
    ai.follow("follow")
    try await idle()
    func notify() async throws {
        ai.changed("follow")
        ai.changed("follow")
        try await idle()
    }
    let first = try library.append(session: "follow", source: "live", event: "one", start: 1, end: 2, text: "new segment")
    try library.switchSegment(session: "follow", segment: "next", at: 3)
    try await notify()
    try library.closeSource(source: "live", at: 4)
    try library.openSource(session: "follow", source: "idea", epoch: 2, kind: "mic", at: 4, thought: true)
    try library.append(session: "follow", source: "idea", event: "mine", start: 5, end: 6, text: "authorized thought")
    try await notify() // No unsealed thoughts
    try library.closeSource(source: "idea", at: 7)
    try await notify()
    try library.openSource(session: "follow", source: "resume", epoch: 3, kind: "external", at: 8, thought: false)
    let last = try library.append(session: "follow", source: "resume", event: "last", start: 9, end: 10, text: "final words")
    try library.finish(session: "follow", at: 11, incomplete: false)
    try await notify()
    let items = try library.timeline(session: "follow").filter { $0.kind == "knowledge" }
    let ids = items.compactMap(\.parent) + manualItems.compactMap(\.parent)
    let counts = try await library.pool.read { db in
        try Int.fetchOne(db, sql: "SELECT count(*) FROM ai_jobs WHERE state='done'") ?? -1
    }
    try #require(ids == [first,"idea",last,manual] && counts == 5)
    let measured: [String:Any] = ["segmentFinalized":ids.contains(first), "thoughtAnalyzed":ids.contains("idea"),
        "manualHandled":ids.contains(manual), "stopFlushed":ids.contains(last), "duplicateCommits":counts-Set(ids+[target]).count]
    print("INTENTS " + String(decoding: try JSONSerialization.data(withJSONObject: measured), as: UTF8.self))
    ai.disable()
    try await idle()
}
