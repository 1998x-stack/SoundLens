import AppKit
import CryptoKit
import Foundation
import Storage
import SwiftUI
import Testing
import Vision
import Synchronization
@testable import SoundLens

private final class Requests: URLProtocol, @unchecked Sendable {
    static let seen = Atomic<Int>(0)
    override class func canInit(with request: URLRequest) -> Bool {
        if let scheme = request.url?.scheme, ["http", "https"].contains(scheme) {
            seen.wrappingAdd(1, ordering: .relaxed)
        }
        return false
    }
}

// Render only the test process's own SwiftUI detail view into an offscreen
// bitmap. The parent workspace is mounted in the same isolated test process.
@MainActor private func labels(_ model: Model) throws -> [String] {
    let content = Workspace(model: model).detail.frame(width: 640, height: 520)
        .background(Color.white).environment(\.colorScheme, .light)
    let host = NSHostingView(rootView: content)
    host.frame = NSRect(x: 0, y: 0, width: 640, height: 520)
    let holder = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer:false)
    holder.isReleasedWhenClosed = false
    holder.contentView = host
    defer { holder.close() }
    host.layoutSubtreeIfNeeded()
    holder.displayIfNeeded()
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    let image = try #require(rep.cgImage)
    let read = VNRecognizeTextRequest()
    read.recognitionLevel = .accurate
    read.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([read])
    return (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }
}

private func emit(_ values: [String:Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: values, options: .sortedKeys)
    print("VIEW " + String(decoding:data,as:UTF8.self))
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_VIEW_FIXTURE"] != nil))
func inspectWorkspace() async throws {
    _ = NSApplication.shared
    let env = ProcessInfo.processInfo.environment
    let path = try #require(env["SL_VIEW_FIXTURE"])
    let root = URL(filePath: path)
    try #require(root.lastPathComponent.hasPrefix("sl-views-"))
    try #require(URLProtocol.registerClass(Requests.self))
    defer { URLProtocol.unregisterClass(Requests.self) }
    let model = try Model(root: root)
    let store = model.library
    let session = "session-fixture"
    if env["SL_VIEW_PHASE"] == "seed" {
        try store.begin(session: session, segment: "first", retain: false)
        try store.openSource(session: session, source: "original", epoch: 1, kind: "external", at: 0, thought: false)
        let id = try store.append(session: session, source: "original", event:"raw",start:1,end:2,text:"15 mg")
        try store.switchSegment(session:session,segment:"second",at:3)
        try store.closeSource(source:"original",at:4)
        try store.openSource(session:session,source:"personal",epoch:2,kind:"mic",at:5,thought:true)
        try store.append(session:session,source:"personal",event:"voice",start:6,end:7,text:"Remember this")
        try store.finish(session:session,at:8,incomplete:false)
        // Seed an unsafe historical candidate directly in the test store. No provider
        // receives this content. The live response validator refuses changed amounts.
        let job = try #require(try store.beginAnalysis(session:session,id:id,
            provider:"https://example.invalid",model:"archive-engine",thoughts:false))
        try store.commitAnalysis(job,refined:"50 mg",items:[])
        try store.revokeAnalysis()
    }
    model.selection = session
    model.refresh()
    for _ in 0..<100 where model.rows.count < 5 { try await Task.sleep(for:.milliseconds(25)) }
    let candidate = try #require(model.rows.first { $0.kind == "revision" })
    let raw = try #require(model.rows.first { $0.kind == "external" })
    try #require(!model.ai.active && raw.id == candidate.parent)
    let host = NSHostingView(rootView: Workspace(model: model))
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1150,height:710),
        styleMask:[.titled,.resizable], backing:.buffered, defer:false)
    window.isReleasedWhenClosed = false
    window.title = "SoundLens · Local workspace test"
    window.contentView = host

    try await Task.sleep(for: .milliseconds(350))
    defer { window.close() }
    func detail(_ row: Entry) async throws -> [String] {
        model.selectedEntry = row
        try await Task.sleep(for: .milliseconds(120))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let values = try labels(model)
        try #require(model.selectedEntry?.id == row.id)
        return values
    }
    let revised = try await detail(candidate)
    let provenance = revised.contains(where: { $0.contains("archive-engine") }) && revised.contains(where: { $0.contains("Source reference") })
    let original = try await detail(raw)
    var correct = 0
    for row in model.rows where ["segment","thought"].contains(row.kind) {
        let result = try await detail(row)
        if result.contains(row.text) && result.contains(row.id) && model.selectedEntry?.id == row.id { correct += 1 }
    }
    let digest = SHA256.hash(data: Data(raw.text.utf8)).map { String(format:"%02x",$0) }.joined()
    try emit(["correct":correct,"provenance":provenance,"candidate":revised.contains("50 mg"),
              "rawVisible":original.contains("15 mg"),"raw":raw.text,"digest":digest,"id":raw.id,
              "http":Requests.seen.load(ordering: .acquiring),"aiDisabled":!model.ai.active,"nodeCount":original.count])
}
