import Foundation
import Testing
import Storage
@testable import SoundLens

@Test func localNoteHistory() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root)
    try library.begin(session: "s", segment: "a", retain: false)
    try library.openSource(session: "s", source: "input", epoch: 1, kind: "mic", at: 0, thought: false)
    let raw = try library.append(session: "s", source: "input", event: "e", start: 0, end: 1, text: "olive")
    try library.finish(session: "s", at: 1, incomplete: false)
    let apple = try #require(try library.search("olive").first)
    let id = try NoteAccess.save(apple, text: "branch", in: library)
    let note = try #require(try library.search("branch").first)
    let revised = try NoteAccess.save(note, text: "orchard", in: library)
    #expect(id == revised)
    let reopened = try Library(root: root)
    let all = try reopened.timeline(session: "s")
    #expect(all.filter { $0.id == id }.count == 2)
    let visible = NoteAccess.latest(all).filter { $0.id == id }
    #expect(visible.count == 1 && visible.first?.version == 2 && visible.first?.parent == raw)
    #expect(try reopened.search("branch").isEmpty)
    #expect(try reopened.search("orchard").first?.id == id)
}
