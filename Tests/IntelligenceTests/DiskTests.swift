import AVFoundation
import Foundation
import Intelligence
import Storage
import Synchronization
import Testing
@testable import Core
@testable import SoundLens

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_PRESSURE"] == "1"))
func sustainedDiskPressure() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let capacity = Mutex<Int>(128 * 1024 * 1024 + 1)
    let model = try Model(root: root, preferences: preferences) { library, folder in
        SessionController(library: library, folder: folder, capacity: { capacity.withLock { $0 } }, authorize: { false })
    }
    let ai = model.ai
    ai.draft = Provider(mode: .local, endpoint: "http://127.0.0.1:1/\(suite)", model: "pressure")
    ai.configure(key: nil)
    for _ in 0..<100 where ai.busy { try await Task.sleep(for: .milliseconds(25)) }
    try #require(ai.active)
    let clip = root.appending(path: "fixture.caf")
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000))
    buffer.frameLength = 16000
    let samples = try #require(buffer.floatChannelData?[0])
    for i in 0..<16000 { samples[i] = Float(i % 23) / 120 }
    let file = try AVAudioFile(forWriting: clip, settings: format.settings)
    for _ in 0..<20 { try file.write(from: buffer) }
    file.close()
    await model.control.start(.file(clip), locale: "en-US", retain: false)
    for _ in 0..<100 where model.live.elapsed == 0 { try await Task.sleep(for: .milliseconds(25)) }
    let id = try #require(model.live.session)
    try #require(model.live.phase == .recording && model.live.elapsed > 0)
    model.resources.memory(warning: true, critical: false)
    ai.follow(id)
    let deferred = ai.automatic == id && ai.pressure && !ai.busy && model.resources.state == .constrained
    try #require(deferred)
    capacity.withLock { $0 -= 1 }
    for _ in 0..<400 where model.live.phase != .idle { try await Task.sleep(for: .milliseconds(50)) }
    let stopped = model.live.phase == .idle && !model.live.notice.isEmpty && model.live.elapsed < 20_000_000_000
    ai.disable()
    for _ in 0..<100 where ai.busy { try await Task.sleep(for: .milliseconds(25)) }
    capacity.withLock { $0 += 1 }
    model.resources.memory(warning: false, critical: false)
    model.resources.receive(constrained: false, critical: false, stability: .milliseconds(100))
    try await Task.sleep(for: .milliseconds(550))
    try #require(model.resources.state == .normal && !ai.pressure)
    let reopened = try Library(root: root)
    let rows = try reopened.timeline(session: id)
    let gaps = rows.filter { $0.kind == "gap" }
    let sessions = try reopened.sessions()
    let sources = try reopened.sources()
    let restarted = model.live.phase != .idle || sessions.count != 1 || sources.count != 1
    try #require(stopped && !restarted && sessions.first?.state == "incomplete" && gaps.count == 1)
    let result: [String:Any] = ["test":"T-E03-1", "observed":[
        "optionalDeferred":deferred, "controlledStop":stopped, "gapRecorded":!gaps.isEmpty,
        "automaticRestart":restarted], "details":["elapsedNS":model.live.elapsed,
            "gapCount":gaps.count, "freeBytesAtStop":128*1024*1024, "transitions":model.resources.transitions]]
    print(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
}
