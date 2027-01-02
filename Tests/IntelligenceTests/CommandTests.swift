import AVFoundation
import Foundation
import Storage
import Testing
@testable import Core
@testable import SoundLens

private actor SuspendedPermission {
    var awaiting = false
    var request: CheckedContinuation<Bool, Never>?
    func acquire() async -> Bool {
        awaiting = true
        return await withCheckedContinuation { request = $0 }
    }
    func grant() { request?.resume(returning: true); request = nil }
}

private func fixture(_ root: URL) throws -> URL {
    let path = root.appendingPathComponent("control.caf")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
    buffer.frameLength = 16000
    let samples = try #require(buffer.floatChannelData?[0])
    for i in 0..<16000 { samples[i] = Float(i % 23) / 120 }
    let sink = try AVAudioFile(forWriting: path, settings: format.settings)
    for _ in 0..<8 { try sink.write(from: buffer) }
    sink.close()
    return path
}

private func observe(_ id: String, _ values: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: ["test":id, "observed":values], options:.sortedKeys)
    print(String(decoding:data,as:UTF8.self))
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(2)))
struct CommandTests {
    @Test func heldShortcut() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try Model(root: root)
        let input = try fixture(root)
        model.hotkeys.model = model
        await model.control.start(.file(input), locale: "en-US", retain: true)
        try await Task.sleep(for: .milliseconds(500))
        let session = try #require(model.live.session)
        let before = try model.library.sources()
        let first = model.live.elapsed
        for _ in 0...10 { model.hotkeys.accept(2, down:true) }
        model.hotkeys.accept(2,down:false)
        try await Task.sleep(for: .milliseconds(500))
        let one = try model.library.timeline(session:session).filter { $0.kind == "segment" }.count
        model.hotkeys.accept(2,down:true)
        model.hotkeys.accept(2,down:false)
        for _ in 0..<100 where model.live.segment != 3 { try await Task.sleep(for: .milliseconds(20)) }
        let latest = model.live.elapsed
        await model.control.stop()
        let rows = try model.library.timeline(session:session)
        let segments = rows.filter { $0.kind == "segment" }
        let after = try model.library.sources()
        try #require(after.count == 1 && before.first?.id == after.first?.id)
        try #require(one == 2 && segments.count == 3 && first > 0 && latest > first)
        try #require(!rows.contains { $0.kind == "gap" })
        try observe("T-U04-2", ["newSegments":segments.count-1,"repeatedCommands":one-2])
        print("Application key handler, 10 repeated downs, release and second press. Physical keyboard not used.")
    }

    @Test func preemptAndRejectLateSuccess() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let files = try AudioFiles(root: root)
        let input = try fixture(root)
        let permit = SuspendedPermission()
        let controller = SessionController(library: library,folder: files.url,authorize: { await permit.acquire() })
        await controller.start(.file(input), locale:"en-US", retain:true)
        try await Task.sleep(for: .milliseconds(250))
        let pending = Task { await controller.toggleThought() }
        for _ in 0..<100 where await !permit.awaiting { try await Task.sleep(for:.milliseconds(10)) }
        try #require(await permit.awaiting)
        await controller.stop()
        let old = try #require(try library.sources().first)
        func frames() throws -> Int64 {
            try files.chunks(old.id).map { try AVAudioFile(forReading:$0).length }.reduce(0,+)
        }
        let stopped = try frames()
        await permit.grant()
        await pending.value
        let later = try frames()
        let sources = try library.sources()
        let saved = try library.sessions().filter { $0.state == "saved" }.count
        let active = sources.filter { $0.end == nil }.count
        try #require(stopped > 0 && stopped == later && sources.count == 1 && saved == 1 && active == 0)
        try #require(await controller.snapshot.phase == .idle)
        try observe("T-A04-1",["finalizations":saved,"activeLeases":active,"postStopFrames":later-stopped])
    }

    @Test func generationSeparation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root)
        let files = try AudioFiles(root: root)
        let input = try fixture(root)
        let controller = SessionController(library: library,folder: files.url)
        await controller.start(.file(input),locale:"en-US",retain:false)
        for _ in 1...7 {
            try await Task.sleep(for: .milliseconds(200))
            await controller.pauseOrResume()
            try #require(await controller.snapshot.phase == .paused)
            await controller.pauseOrResume()
            try #require(await controller.snapshot.phase == .recording)
        }
        let states = try library.sources().sorted { $0.start < $1.start }
        try #require(states.count == 8)
        let last = states[6].id, current = states[7].id
        var accepted = [Int]()
        for (generation, id) in [(7,last),(8,current)] {
            do {
                try await controller.receive(.level(0.1), id:id)
                accepted.append(generation)
            } catch is CancellationError {}
        }
        var rollbacks = 0
        do { try await controller.receive(.endOfFile,id:last); rollbacks += 1 }
        catch is CancellationError {}
        try await Task.sleep(for: .milliseconds(150))
        if await controller.snapshot.phase != .recording { rollbacks += 1 }
        await controller.stop()
        try #require(accepted == [8] && rollbacks == 0)
        try observe("T-A04-2",["acceptedGenerations":accepted,"stateRollbacks":rollbacks])
    }
}
