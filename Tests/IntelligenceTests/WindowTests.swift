import Foundation
import GRDB
import Intelligence
@testable import Storage
@testable import SoundLens
import Testing

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_WINDOW_PORT"] != nil))
func atomicReviewedWindow() async throws {
    let suite = UUID().uuidString
    let root = FileManager.default.temporaryDirectory.appending(path: suite)
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer {
        try? FileManager.default.removeItem(at: root)
        prefs.removePersistentDomain(forName: suite)
    }
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["SL_WINDOW_PORT"] ?? ""))
    let store = try Library(root: root)
    try store.begin(session: "s", segment: "g", retain: false)
    try store.openSource(session: "s", source: "a", epoch: 1, kind: "external", at: 0, thought: false)
    for (index, word) in ["outside", "left", "right", "outside"].enumerated() {
        try store.append(session: "s", source: "a", event: String(index), start: Int64(index), end: Int64(index+1), text: word)
    }
    try store.finish(session: "s", at: 4, incomplete: false)
    let ai = Assistant(library: store, preferences: prefs)
    ai.draft = Provider(mode: .local, endpoint: "http://127.0.0.1:\(port)/\(suite)", model: "fixture")
    func idle() async throws {
        for _ in 0..<250 where ai.busy { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!ai.busy)
    }
    ai.configure(key: nil)
    try await idle()
    let reviewed = try ai.review("s", segment: "g", start: 1, end: 3)
    try #require(reviewed.window.ids.count == 2)
    for expected in [0, 2, 2] {
        ai.confirm(reviewed, currentSession: "s")
        try await idle()
        let claims = try store.timeline(session: "s").filter { $0.kind == "knowledge" }
        let counts = try await store.pool.read { db in
            try [Int.fetchOne(db, sql: "SELECT count(*) FROM ai_artifacts") ?? -1,
                 Int.fetchOne(db, sql: "SELECT count(*) FROM ai_jobs WHERE state='running'") ?? -1,
                 Int.fetchOne(db, sql: "SELECT cursor FROM ai_cursors WHERE segment_id='g'") ?? 0,
                 Int.fetchOne(db, sql: "SELECT count(DISTINCT json_extract(body,'$.setID')) FROM ai_artifacts") ?? -1]
        }
        try #require(claims.count == expected && counts == [expected,0,expected,expected / 2])
        if expected > 0 { try #require(claims.compactMap(\.parent) == reviewed.window.ids) }
    }
}
