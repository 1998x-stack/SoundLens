import AppKit
import Audio
import Foundation
import Storage
import SwiftUI
import Testing
@testable import SoundLens

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_LESSON"] != nil))
func lectureBookmark() async throws {
    _ = NSApplication.shared
    let env = ProcessInfo.processInfo.environment
    let temp = URL(filePath: try #require(env["SL_LESSON"]), directoryHint: .isDirectory)
    let model = try Model(root: temp.appending(path: "Library"))
    let store = model.library
    let record = env["SL_PHASE"] == "record"
    let start = ContinuousClock.now
    if record {
        try #require(model.sessions.isEmpty && !model.ai.active)
        let trace = LatencyTrace()
        await model.control.start(.file(temp.appending(path: "lesson.wav")), locale: "en-US", retain: false, trace: trace)
        var marked = false
        while true {
            let state = await model.control.snapshot
            if state.phase == .idle { break }
            if !marked && state.elapsed >= 305_000_000_000 {
                await model.control.mark(bookmark: true)
                marked = true
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let stopped = await model.control.snapshot
        let info: [String:Any] = ["counters":trace.counters,"timing":trace.timestamps,
                                  "elapsedNS":stopped.elapsed,"notice":stopped.notice,
                                  "budget":model.resources.state.rawValue,"marked":marked]
        try JSONSerialization.data(withJSONObject:info).write(to:temp.appending(path:"diagnostic.json"),options:.atomic)
        try #require(marked && ContinuousClock.now - start >= .seconds(600))
        try #require(stopped.notice.isEmpty && trace.counters["frames"] == 9_600_000)
    }
    let elapsed = start.duration(to: .now).components
    let sessions = try store.sessions()
    let session = try #require(sessions.first)
    try #require(sessions.count == 1 && session.state == "saved" && session.duration == 600_000_000_000)
    let rows = try store.timeline(session: session.id)
    let marks = rows.filter { $0.kind == "bookmark" }
    let mark = try #require(marks.first)
    try #require(marks.count == 1 && !rows.contains { $0.kind == "gap" })
    let inside = (300_000_000_000..<314_000_000_000).contains(mark.start)
    let source = try #require(try store.sources().first)
    try #require(inside && !source.incomplete && !source.retain)
    var report: [String:Any] = ["process":getpid(),"mark":mark.start,"source":source.id,
        "duration":session.duration,"elapsed":elapsed.seconds,"inside":inside]
    if !record {
        model.selection = session.id
        model.query = "sediment"
        model.refresh()
        for _ in 0..<100 where model.rows.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let hit = try #require(model.rows.first { entry in
            entry.kind == "external" && entry.source == source.id && entry.session == session.id &&
            entry.end > 300_000_000_000 && entry.start < 314_000_000_000 &&
            entry.text.localizedCaseInsensitiveContains("sediment")
        })
        model.selectedEntry = hit
        let view = NSHostingView(rootView: Workspace(model: model).detail.frame(width: 650,height: 480))
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:650,height:480), styleMask:.borderless,
                              backing:.buffered, defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(350))
        view.layoutSubtreeIfNeeded()
        let opened = window.isVisible && model.selectedEntry == hit && rows.contains(hit)
        try #require(opened)
        report["opened"] = opened
        report["start"] = hit.start
        report["end"] = hit.end
    }
    print("LESSON " + String(decoding:try JSONSerialization.data(withJSONObject: report),as:UTF8.self))
}
