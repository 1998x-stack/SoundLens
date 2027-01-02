import AVFoundation
import Core
import Foundation
import GRDB
import Testing
@testable import Storage

private func emit(_ test: String, _ observed: [String:Any], _ details: [String:Any]) throws {
    let lines = try JSONSerialization.data(withJSONObject: ["test": test, "observed": observed, "details": details],
                                           options: .sortedKeys)
    print(String(decoding: lines, as: UTF8.self))
}

// Use the installed voice to render only to a private file. Insert a known
// half-second pause without depending on voice-specific markup.
private func speech(in root: URL) throws -> URL {
    let clip = root.appendingPathComponent("phrase.aiff")
    let voice = Process()
    voice.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    voice.arguments = ["-v", "Samantha", "-o", clip.path, "We planted a rose in the garden."]
    try voice.run()
    voice.waitUntilExit()
    try #require(voice.terminationStatus == 0)
    let file = try AVAudioFile(forReading: clip)
    let format = file.processingFormat
    let phrase = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(file.length)))
    try file.read(into: phrase)
    let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(format.sampleRate / 2)))
    silence.frameLength = silence.frameCapacity
    let planes = try #require(silence.floatChannelData)
    for i in 0..<Int(format.channelCount) { planes[i].update(repeating: 0, count: Int(silence.frameLength)) }
    let url = root.appendingPathComponent("with-pause.caf")
    let sink = try AVAudioFile(forWriting: url, settings: format.settings)
    for buffer in [phrase, silence, phrase] { try sink.write(from: buffer) }
    sink.close()
    return url
}

private func run(_ input: URL, store: Library, files: AudioFiles, retained: Bool,
                 realtime: Bool) async throws -> (session: String, partial: Bool, state: LiveState) {
    let control = SessionController(library: store, folder: files.url)
    await control.start(.file(input), locale: "en-US", retain: retained, realtime: realtime)
    var partial = false
    for await state in control.updates {
        if !state.partial.isEmpty && state.phase == .recording { partial = true }
        if state.phase == .idle { break }
    }
    let state = await control.snapshot
    let session = try #require(state.session)
    return (session,partial,state)
}

private func playable(_ files: AudioFiles, source: String) async throws -> Bool {
    guard let url = try? files.chunks(source).first else { return false }
    let player = try AVAudioPlayer(contentsOf: url)
    player.volume = 0
    defer { player.stop() }
    guard player.prepareToPlay(), player.play() else { return false }
    try await Task.sleep(for: .milliseconds(200))
    return player.currentTime > 0 && player.isPlaying && player.volume == 0
}

@Suite(.serialized)
struct RecoveryTests {
    @Test(.timeLimit(.minutes(2)))
    func nativeRangeReplayAndCitationPlayback() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Library(root: root)
        let files = try AudioFiles(root: root)
        let input = try speech(in: root)
        var playableIDs = 0
        var deletedPlayback = false
        var citations = 0
        for retain in [true,false] {
            let run = try await run(input, store: db, files: files, retained: retain, realtime: retain)
            let reopened = try Library(root: root)
            let sessions = try reopened.sessions()
            let session = try #require(sessions.first(where: { $0.id == run.session }))
            try #require(session.state == "saved" && session.retain == retain)
            let units = try reopened.timeline(session: run.session).filter { $0.kind == "external" }
            let final = try #require(units.last)
            let source = try #require(final.source)
            let hits = try reopened.search(final.text, session: run.session)
            if hits.contains(where: { $0.id == final.id && $0.source == source }) { citations += 1 }
            if retain {
                let replay = try reopened.append(session: run.session, source: source,
                    event: "\(final.start)-\(final.end)", start: final.start, end: final.end, text: final.text)
                let after = try reopened.timeline(session: run.session).filter { $0.kind == "external" }
                let duplicate = after.count - units.count
                let invalid = units.filter { $0.start < 0 || $0.end <= $0.start || $0.end > session.duration }.count
                try #require(run.partial && final.id == replay && duplicate == 0 && invalid == 0 && after == units)
                try emit("T-S02-1", ["partialSeen": run.partial, "finalSeen": !units.isEmpty,
                                     "duplicateRows": duplicate, "invalidRanges": invalid],
                         ["source": "local synthetic speech", "pauseMS": 500, "durationNS": session.duration,
                          "rangesNS": units.map { [$0.start,$0.end] }, "rowsAfterReplay": after.count])
            }
            let exists = FileManager.default.fileExists(atPath: files.url.appendingPathComponent(source).path)
            try #require(exists == retain)
            let played = try await playable(files, source: source)
            if retain && played { playableIDs += 1 }
            if !retain { deletedPlayback = played }
        }
        try #require(playableIDs == 1 && !deletedPlayback && citations == 2)
        let count = try FileManager.default.contentsOfDirectory(atPath: files.url.path).count
        try #require(count == 1)
        try emit("T-U06-3", ["playableArchives": playableIDs, "deletedPlayback": deletedPlayback,
                             "textCitations": citations], ["audioFolders": count, "player": "muted AVAudioPlayer"])
    }

    @Test(.timeLimit(.minutes(1)))
    func failedRecognitionDeliveryExpires() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Library(root: root)
        let files = try AudioFiles(root: root)
        let input = try speech(in: root)
        // Force a real final delivery to fail after the writer has accepted samples.
        try await db.pool.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_final BEFORE INSERT ON transcript_units BEGIN
                   SELECT RAISE(ABORT,'injected delivery fault');
                END
                """)
        }
        let run = try await run(input, store: db, files: files, retained: false, realtime: false)
        let reopened = try Library(root: root)
        let sources = try reopened.sources()
        let source = try #require(sources.first)
        let failure = source.incomplete && !run.state.notice.isEmpty
        let rows = try reopened.timeline(session: run.session)
        try #require(failure && rows.contains { $0.kind == "gap" } && !rows.contains { $0.kind == "external" })
        let directory = files.url.appendingPathComponent(source.id)
        let date = try #require(try directory.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let pending = try files.reconcile(sources, now: date.addingTimeInterval(86_399))
        let sealed = try files.chunks(source.id)
        let available = pending.count == 1 && !sealed.isEmpty
        let expired = try files.reconcile(sources, now: date.addingTimeInterval(86_400))
        let retained = FileManager.default.fileExists(atPath: directory.path)
        try #require(available && expired.isEmpty && !retained)
        try emit("T-A03-3", ["availableBeforeLimit": available, "retainedAfterLimit": retained,
                             "failureVisible": failure], ["injected": "ASR final commit rejected",
                             "sealedChunks": sealed.count, "ageSeconds": [86_399,86_400]])
    }
}
