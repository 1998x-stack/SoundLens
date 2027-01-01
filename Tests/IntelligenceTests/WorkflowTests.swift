import Foundation
import Storage
import Intelligence
import Testing
@testable import SoundLens

@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SOUNDLENS_FIXTURE_PORT"] != nil))
func localWorkflow() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root)
    for session in ["A","B"] {
        try library.begin(session: session, segment: session+"-g", retain: false)
        try library.openSource(session: session, source: session+"-s", epoch: 1, kind: "external", at: 0, thought: false)
        try library.append(session: session, source: session+"-s", event: "1", start: 1, end: 2,
                           text: session == "A" ? "review quartz" : "quartz other-canary")
        try library.closeSource(source: session+"-s", at: 3)
        try library.openSource(session: session, source: session+"-t", epoch: 2, kind: "mic", at: 4, thought: true)
        try library.append(session: session, source: session+"-t", event: "2", start: 5, end: 6, text: "quartz thought-canary")
        try library.finish(session: session, at: 8, incomplete: false)
    }
    let port = try #require(UInt16(ProcessInfo.processInfo.environment["SOUNDLENS_FIXTURE_PORT"] ?? ""))
    let suite = UUID().uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let ai = Assistant(library: library, preferences: prefs)
    ai.draft = Provider(mode: .local, endpoint: "http://127.0.0.1:\(port)/\(suite)", model: "fixture")
    func waitForIdle() async throws {
        for _ in 0..<500 where ai.busy { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!ai.busy)
    }
    #expect(!ai.active)
    ai.configure(key: nil)
    try await waitForIdle()
    try #require(ai.active)
    ai.test()
    try await waitForIdle()
    #expect(ai.status.contains("succeeded"))
    ai.question = "quartz"
    let before = try library.timeline(session: "A")
    ai.ask("A")
    try await waitForIdle()
    let answer = try #require(ai.result)
    #expect(answer.quote == "review quartz" && before.contains { $0.id == answer.id })
    #expect(try library.timeline(session: "A") == before)
    ai.follow("A")
    try await waitForIdle()
    ai.changed("A")
    try await waitForIdle()
    ai.disable()
    try await waitForIdle()
    let rows = try library.search("quartz", session: "A")
    #expect(rows.filter { $0.kind == "knowledge" && $0.parent == answer.id }.count == 1)
    #expect(rows.filter { $0.kind == "revision" && $0.text == "Review quartz." }.count == 1)
    #expect(rows.filter { $0.kind == "external" && $0.text == "review quartz" }.count == 1)
    #expect(try library.search("quartz", session: "B").count == 2)
    let restarted = Assistant(library: library, preferences: prefs)
    #expect(!restarted.active && restarted.draft == ai.draft)
}
