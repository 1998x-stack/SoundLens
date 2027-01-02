import Core
import Foundation
import Storage
import Testing

struct SessionTests {
    @Test func finalAndPartial() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        try library.begin(session: "one", segment: "a", retain: false)
        try library.openSource(session: "one", source: "input", epoch: 1, kind: "external", at: 0, thought: false)
        var subtitles = Captions()
        func deliver(_ text: String, _ start: Int64, _ end: Int64) throws {
            try library.append(session: "one", source: "input", event: String(start), start: start, end: end, text: text)
        }
        try deliver("A",0,1)
        subtitles.apply("A", start: 0, end: 1, final: true)
        subtitles.apply("B", start: 1, end: 2, final: false)
        #expect(subtitles.text == "B")
        subtitles.apply("BC", start: 1, end: 3, final: false)
        #expect(subtitles.text == "BC")
        for _ in 0..<2 {
            try deliver("BC",1,3)
            subtitles.apply("BC", start: 1, end: 3, final: true)
        }
        subtitles.apply("B", start: 1, end: 2, final: false)
        let units = try library.timeline(session: "one").filter { $0.kind == "external" }
        let visible = units.map(\.text).joined() + subtitles.text
        #expect(visible == "ABC")
        #expect(units.count == 2 && subtitles.text.isEmpty)
        print(#"{"test":"T-U03-1","observed":{"visibleText":"\#(visible)","finalUnits":\#(units.count),"volatileRanges":\#(subtitles.text.isEmpty ? 0 : 1)}}"#)
    }

    @Test func expiryAndRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Library(root: root)
        let audio = try AudioFiles(root: root)
        let id = UUID().uuidString
        let chunk = audio.url.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: chunk, withIntermediateDirectories: false)
        try store.begin(session: "s", segment: "g", retain: false)
        try store.openSource(session: "s", source: id, epoch: 1, kind: "external", at: 0, thought: false)
        try store.append(session: "s", source: id, event: "first", start: 1, end: 2, text: "quartz")
        #expect(try store.recover() == ["s"])
        #expect(try store.recover().isEmpty)
        let failure = try store.sessions().first?.state == "incomplete"
        let date = try #require(try chunk.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let before = try audio.reconcile(store.sources(), now: date.addingTimeInterval(86399)).count == 1
        let available = before && FileManager.default.fileExists(atPath: chunk.path)
        _ = try audio.reconcile(store.sources(), now: date.addingTimeInterval(86400))
        let retained = FileManager.default.fileExists(atPath: chunk.path)
        #expect(failure && available && !retained)
        #expect(try store.search("quartz").count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func stopDuringStart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Library(root: root)
        let audio = try AudioFiles(root: root)
        let controller = SessionController(library: store, folder: audio.url)
        await controller.start(.file(root.appendingPathComponent("missing")), locale: "en-US", retain: false)
        #expect(try store.sessions().isEmpty)
        #expect(await controller.snapshot.phase == .idle)
        #expect(await !controller.snapshot.notice.isEmpty)
        let file = root.appendingPathComponent("speech.aiff")
        let synth = Process()
        synth.executableURL = URL(filePath: "/usr/bin/say")
        synth.arguments = ["-v", "Samantha", "-o", file.path, "Start and stop test."]
        try synth.run()
        synth.waitUntilExit()
        try #require(synth.terminationStatus == 0)
        for _ in 0..<8 {
            let task = Task { await controller.start(.file(file), locale: "en-US", retain: false) }
            for await state in controller.updates where state.phase == .preparing { break }
            await controller.stop()
            await task.value
            #expect(await controller.snapshot.phase == .idle)
            #expect(try store.sources().allSatisfy { $0.end != nil })
        }
        #expect(try store.sessions().count == 8)
    }
}

@Test(.timeLimit(.minutes(1))) func retainedReplay() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root)
    let audio = try AudioFiles(root: root)
    let input = root.appendingPathComponent("spoken.aiff")
    let voice = Process()
    voice.executableURL = URL(filePath: "/usr/bin/say")
    voice.arguments = ["-v", "Samantha", "-o", input.path, "This is a book about gardening."]
    try voice.run()
    voice.waitUntilExit()
    try #require(voice.terminationStatus == 0)
    var current = input
    for retain in [true,false] {
        let controller = SessionController(library: library, folder: audio.url)
        await controller.start(.file(current), locale: "en-US", retain: retain, realtime: false)
        for await state in controller.updates where state.phase == .idle { break }
        let final = await controller.snapshot
        let session = try #require(final.session)
        let opened = try Library(root: root)
        let id = try #require(try opened.sourceIDs(session: session, includingThoughts: true).first)
        #expect(final.notice.isEmpty)
        #expect(try opened.timeline(session: session).contains { $0.source == id && !$0.text.isEmpty })
        if retain {
            current = try #require(try audio.chunks(id).first)
        } else {
            #expect(!FileManager.default.fileExists(atPath: audio.url.appendingPathComponent(id).path))
            #expect(FileManager.default.fileExists(atPath: current.path))
        }
    }
}

@Test func randomizedRepeatedKeys() {
    var held: Set<UInt32> = []
    var latch = KeyLatch()
    var seed: UInt64 = 42
    for _ in 0..<20000 {
        seed = seed &* 6364136223846793005 &+ 1
        let id = UInt32((seed >> 32) % 6) + 1
        let down = seed >> 60 > 3
        let accepted = latch.handle(id, down: down)
        #expect(accepted == (down && !held.contains(id)))
        if down { held.insert(id) } else { held.remove(id) }
    }
}
