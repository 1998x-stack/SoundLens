import Audio
import AVFoundation
import Core
import Foundation
import Storage
import Testing

private actor Reader {
    private(set) var visits = 0
    private(set) var premature = 0
    private(set) var committed = false
    func check(_ db: Library, _ folder: URL) async {
        visits += 1
        do {
            let rows = try db.sessions()
            guard let session = rows.first else { return }
            let finals = try db.timeline(session: session.id).filter { $0.kind == "external" }
            guard let source = finals.first?.source else { return }
            committed = true
            // Allow the writer and close path to progress while the actual
            // SpeechTranscriber results reader still owns the epoch.
            try await Task.sleep(for: .milliseconds(300))
            let path = folder.appending(path: source)
            if !FileManager.default.fileExists(atPath: path.path) ||
                (try? FileManager.default.contentsOfDirectory(atPath: path.path).isEmpty) != false {
                premature += 1
            }
        } catch { premature += 1 }
    }
}

private func report(_ test: String, _ observed: [String:Any], _ details: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: ["test":test,"observed":observed,"details":details],
                                          options:.sortedKeys)
    print(String(decoding:data,as:UTF8.self))
}

@Suite(.serialized)
struct CueTests {
    @Test(.timeLimit(.minutes(2)))
    func isolatedFileMeasurements() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let phrase = root.appending(path: "speech.wav")
        let command = Process()
        command.executableURL = URL(filePath: "/usr/bin/say")
        command.arguments = ["-v","Samantha","-o",phrase.path,"--file-format=WAVE","--data-format=LEI16@16000",
                             "We planted roses in the garden on Saturday."]
        try command.run()
        command.waitUntilExit()
        try #require(command.terminationStatus == 0)
        let spoken = try AVAudioFile(forReading: phrase)
        let format = spoken.processingFormat
        let sample = try #require(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:UInt32(spoken.length)))
        try spoken.read(into:sample)
        let data = try #require(sample.floatChannelData?[0])
        let pad = try #require(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:8000))
        pad.frameLength = 8000
        pad.floatChannelData?[0].update(repeating:0,count:8000)
        for i in 0..<Int(sample.frameLength) { data[i] *= 0.1 }
        let voiced = (0..<Int(sample.frameLength)).filter { abs(data[$0]) > 0.0001 }.count
        try #require(voiced > 500)
        let input = root.appending(path:"quiet.caf")
        let output = try AVAudioFile(forWriting:input,settings:format.settings)
        for part in [pad,sample,pad] { try output.write(from:part) }
        output.close()
        let expected = Int(sample.frameLength)+16000
        var searched = 0, cleaned = 0, blocked = 0
        for mode in ["disabled","fault","negative","active"] {
            let folder = root.appending(path:mode)
            let db = try Library(root:folder)
            let files = try AudioFiles(root:folder)
            let control = SessionController(library:db,folder:files.url)
            let reader = Reader()
            let cues = AcousticCues(channel:mode == "fault" ? 1 : 0, threshold:mode == "negative" ? 1 : 0.0001)
            let trace = mode == "disabled" ? LatencyTrace() : LatencyTrace(cues:cues) {
                await reader.check(db,files.url)
            }
            await control.start(.file(input),locale:"en-US",retain:false,realtime:false,trace:trace)
            for await update in control.updates where update.phase == .idle { break }
            let reopened = try Library(root:folder)
            let session = try #require(try reopened.sessions().first)
            let units = try reopened.timeline(session:session.id).filter { $0.kind == "external" }
            let first = try #require(units.first)
            let readable = try reopened.search(first.text).contains { $0.id == first.id && $0.source == first.source }
            let remaining = try FileManager.default.contentsOfDirectory(atPath:files.url.path).count
            let counters = cues.observation
            try #require(remaining == 0 && readable && !session.retain && session.state == "saved")
            if mode == "disabled" || mode == "fault" {
                if readable { searched += 1 }
                if remaining == 0 { cleaned += 1 }
                if units.isEmpty || session.state != "saved" { blocked += 1 }
            }
            switch mode {
            case "disabled":
                try #require(counters.inspected == 0)
            case "fault":
                let premature = await reader.premature
                let visits = await reader.visits
                try #require(await reader.committed)
                try #require(counters.failures == 1 && visits > 0 && premature == 0)
                try report("T-A03-2",["prematureDeletes":premature,"remainingAudio":remaining,"rawReadable":readable],
                           ["openReaderChecks":visits,"optionalFailures":counters.failures,"readerDelayMS":300])
                try report("T-S03-1",["searchableRuns":searched,"cleanupRuns":cleaned,"blockedCommits":blocked],
                           ["modes":["disabled","invalid channel"],"failures":counters.failures])
            case "negative":
                let written = try #require(trace.counters["frames"])
                try #require(counters.belowThreshold == expected && counters.analyzed == 0)
                try #require(counters.analyzerFrames == expected && written == Int64(expected))
                try report("T-A02-2",["missingWriterFrames":expected-Int(written),
                                       "missingVoicedFrames":expected-counters.analyzerFrames],
                           ["inputFrames":expected,"aboveNoise":voiced,"writer":written,
                            "asrQueued":counters.analyzerFrames,"negative":counters.belowThreshold])
            default:
                try #require(counters.analyzed > 0 && counters.failures == 0 && counters.belowThreshold >= 8000)
                print("Optional pitch windows evaluated=\(counters.analyzed) identity assignments=0")
            }
        }
    }
}
