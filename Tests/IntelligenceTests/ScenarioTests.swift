import Audio
import Core
import Foundation
import Storage
import Testing
@testable import SoundLens

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_SCENARIOS"] != nil))
func nativeScenarioFiles() async throws {
    let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["SL_SCENARIOS"]))
    let model = try Model(root: folder.appending(path:"Library"))
    let cases = [("meeting.wav","library"),("lecture.mov","volume"),("keynote.wav","garden")]
    var engines = Set<String>(), sessions = Set<String>()
    var trials = [[String:Any]]()
    for (path, keyword) in cases {
        let trace = LatencyTrace()
        try #require(model.live.phase == .idle && !model.ai.active)
        let controller = model.control
        await controller.start(.file(folder.appending(path:path)), locale:"en-US", retain:false, trace:trace)
        var running = false
        while true {
            let state = await controller.snapshot
            if state.phase == .idle { break }
            running = running || state.phase == .recording
            try await Task.sleep(for:.milliseconds(50))
        }
        let state = await controller.snapshot
        let session = try #require(state.session)
        let rows = try model.library.timeline(session:session)
        let hits = try model.library.search(keyword,session:session)
        try #require(running && state.notice.isEmpty && !hits.isEmpty)
        try #require(!rows.contains { $0.kind == "gap" })
        try #require(trace.timestamps["analyzerInit"] != nil && trace.timestamps["persisted"] != nil)
        let sources = try model.library.sources().filter { $0.session == session }
        try #require(sources.count == 1 && sources[0].kind == "external" && !sources[0].incomplete)
        sessions.insert(session)
        engines.insert(String(reflecting:type(of:controller)))
        trials.append(["file":path, "frames":trace.counters["frames"] ?? 0,
                       "finals":rows.filter { $0.kind == "external" }.count, "keywordHits":hits.count,
                       "durationNS":state.elapsed])
        for _ in 0..<50 where model.live.phase != .idle { try await Task.sleep(for:.milliseconds(10)) }
    }
    let reopened = try Library(root:folder.appending(path:"Library"))
    let saved = try reopened.sessions().filter { $0.state == "saved" }
    try #require(saved.count == 3 && Set(saved.map(\.id)) == sessions && engines.count == 1)
    let report: [String:Any] = ["test":"T-P02-2","observed":["completedSessions":saved.count,
        "engineImplementations":engines.count],"details":["controller":Array(engines),
        "trials":trials,"synthetic":true,"templates":false]]
    print("ROLES "+String(decoding:try JSONSerialization.data(withJSONObject:report),as:UTF8.self))
}
