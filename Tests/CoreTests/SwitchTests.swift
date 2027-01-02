import AVFoundation
import Foundation
import Storage
import Testing
@testable import Core

private actor PermissionGate {
    private var continuation: CheckedContinuation<Bool, Never>?
    var waiting: Bool { continuation != nil }
    func suspend() async -> Bool { await withCheckedContinuation { continuation = $0 } }
    func resolve() { continuation?.resume(returning: true); continuation = nil }
}

private struct Files {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let library: Library
    let audio: AudioFiles
    let input: URL
    init() throws {
        library = try Library(root: root)
        audio = try AudioFiles(root: root)
        input = root.appendingPathComponent("input.caf")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80000))
        buffer.frameLength = 80000
        let channel = try #require(buffer.floatChannelData?[0])
        for i in 0..<80000 { channel[i] = 0.02 * sin(Float(i) / 4) }
        let file = try AVAudioFile(forWriting: input, settings: format.settings)
        try file.write(from: buffer)
        file.close()
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

@Suite(.serialized, .timeLimit(.minutes(2)))
struct SwitchTests {
    @Test func lateMicrophonePermission() async throws {
        let fixture = try Files()
        defer { fixture.clean() }
        let permission = PermissionGate()
        let control = SessionController(library: fixture.library, folder: fixture.audio.url,
                                         authorize: { await permission.suspend() })
        await control.start(.file(fixture.input), locale: "en-US", retain: false)
        try #require(await control.snapshot.phase == .recording)
        let pending = Task { await control.toggleThought() }
        for _ in 0..<100 where await !permission.waiting {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await permission.waiting)
        await control.stop()
        let before = await control.snapshot
        await permission.resolve()
        await pending.value
        await control.stop()
        let after = await control.snapshot
        let sources = try fixture.library.sources()
        let saved = try fixture.library.sessions().filter { $0.state == "saved" }.count
        let active = sources.filter { $0.end == nil }.count
        let frames = after.elapsed - before.elapsed
        #expect(before.phase == .idle && after.phase == .idle && before.revision == after.revision)
        #expect(active == 0 && sources.count == 1 && saved == 1 && frames == 0)
        #expect(sources.allSatisfy { !$0.thought && $0.kind == "external" })
        let rollbacks = before.phase != after.phase || before.revision != after.revision ? 1 : 0
        print("Permission suspended then stop then late success. saved=\(saved) active=\(active) extraNS=\(frames)")
        print("Race stateRegressions=\(rollbacks) leasesAfterStop=\(active)")

    }

    @Test func resumeOwnedFramesOnly() async throws {
        let fixture = try Files()
        defer { fixture.clean() }
        let control = SessionController(library: fixture.library, folder: fixture.audio.url, authorize: { false })
        await control.start(.file(fixture.input), locale: "en-US", retain: true)
        await control.toggleThought()
        #expect(await control.snapshot.phase == .recording)
        try await Task.sleep(for: .milliseconds(450))
        await control.pauseOrResume()
        let old = try #require(try fixture.library.sources().first)
        let paused = await control.snapshot
        try #require(paused.phase == .paused)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await control.snapshot.elapsed == paused.elapsed)
        await control.pauseOrResume()
        try #require(await control.snapshot.phase == .recording)
        await #expect(throws: CancellationError.self) { try await control.receive(.level(1), id: old.id) }
        await #expect(throws: CancellationError.self) { try await control.receive(.endOfFile, id: old.id) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await control.snapshot.phase == .recording)
        for await view in control.updates where view.phase == .idle { break }
        let sources = try fixture.library.sources().sorted { $0.start < $1.start }
        try #require(sources.count == 2)
        let chunks = try sources.flatMap { try fixture.audio.chunks($0.id) }
        let lengths = try chunks.map { try AVAudioFile(forReading: $0).length }
        let total = lengths.reduce(0,+)
        #expect(total == 80_000 && sources[0].end != nil && sources[1].end != nil)
        #expect(try fixture.library.sessions().first?.state == "saved")
        print("File pause and resume epochs=\(sources.count) frames=\(total) stale level and completion rejected")
    }

    @Test func changedFileDoesNotResume() async throws {
        let fixture = try Files()
        defer { fixture.clean() }
        let control = SessionController(library: fixture.library, folder: fixture.audio.url)
        await control.start(.file(fixture.input), locale: "en-US", retain: false)
        try await Task.sleep(for: .milliseconds(150))
        await control.pauseOrResume()
        try Data("replaced".utf8).write(to: fixture.input, options: .atomic)
        await control.pauseOrResume()
        #expect(await control.snapshot.phase == .idle)
        #expect(try fixture.library.sessions().first?.state == "incomplete")
        #expect(try fixture.library.sources().count == 1)
    }
}
