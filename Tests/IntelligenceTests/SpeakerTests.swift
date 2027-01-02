import AppKit
import Foundation
import Storage
import SwiftUI
import Testing
@testable import SoundLens

// Read the real SwiftUI controls and visible cell text in this process only.
// No AXUIElement calls, screen capture, VoiceOver or system setting changes.
@MainActor private func controls(_ node: AnyObject, depth: Int = 0) -> [AnyObject] {
    guard depth < 16 else { return [] }
    let children = node.accessibilityChildren?() ?? []
    return [node] + children.flatMap { controls($0 as AnyObject, depth: depth + 1) }
}

@MainActor private func visibleRows(_ host: NSView) -> [[String]] {
    var rows: [[String]] = []
    for case let table as NSTableView in controls(host) {
        for index in 0..<table.numberOfRows {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) else { continue }
            rows.append(controls(cell).compactMap { node in
                guard let item = node as? NSObject,
                      item.responds(to: #selector(NSAccessibilityProtocol.accessibilityValue)) else { return nil }
                return item.value(forKey: "accessibilityValue") as? String
            })
        }
    }
    return rows
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SL_SPEAKER_LABELS"] == "1"))
func speakerOverlay() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let model = try Model(root: root)
    let store = model.library
    try store.begin(session: "s", segment: "g", retain: false)
    try store.openSource(session: "s", source: "external", epoch: 1, kind: "external", at: 0, thought: false)
    try store.append(session: "s", source: "external", event: "original", start: 0, end: 1, text: "Quartz")
    try store.closeSource(source: "external", at: 1)
    try store.openSource(session: "s", source: "personal", epoch: 2, kind: "mic", at: 2, thought: true)
    try store.append(session: "s", source: "personal", event: "thought", start: 2, end: 3, text: "Topaz")
    try store.finish(session: "s", at: 3, incomplete: false)
    model.selection = "s"
    model.refresh()
    for _ in 0..<100 where model.rows.count < 3 { try await Task.sleep(for: .milliseconds(20)) }
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1170, height: 720),
                          styleMask: [.titled,.resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let host = NSHostingView(rootView: Workspace(model: model).environment(\.accessibilityEnabled, true))
    window.contentView = host
    window.orderBack(nil)
    func rows() async throws -> [[String]] {
        try await Task.sleep(for: .milliseconds(550))
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        return visibleRows(host)
    }
    func press() throws {
        let toggle = try #require(controls(host).first { $0.accessibilityLabel?() == "Speaker labels" })
        try #require(toggle.accessibilityPerformPress?() == true)
    }
    let hidden = try await rows()
    try #require(hidden.contains(["00:00:00", "External audio", "Quartz"]))
    try #require(hidden.contains(["00:00:00", "Microphone thought", "Topaz"]))
    try #require(!hidden.flatMap { $0 }.contains("Speaker unknown"))
    try press()
    let shown = try await rows()
    let external = try #require(shown.first { $0.last == "Quartz" })
    let thought = try #require(shown.first { $0.last == "Topaz" })
    try #require(external.count == 4 && thought.count == 4)
    let distinct = external[1] == "External audio" && thought[1] == "Microphone thought"
    let invented = [external[2],thought[2]].filter { $0 != "Speaker unknown" }.count
    try #require(distinct && invented == 0)
    try #require(shown.flatMap { $0 }.filter { $0 == "Speaker unknown" }.count == 2)
    try press()
    let restored = try await rows()
    try #require(restored == hidden)

    // Removing the external source must not erase or reattribute the microphone thought.
    let original = try #require(try store.search("Topaz").first)
    try store.forget(session: "s", includingThoughts: false)
    let reopened = try Library(root: root)
    let survivors = try reopened.search("Topaz")
    let independent = survivors == [original] && original.kind == "thought" && original.id == "personal"
    try #require(independent && (try reopened.search("Quartz").isEmpty))
    let record: [String:Any] = [
        "test": "T-U03-3",
        "observed": ["inventedIdentities": invented, "sourceLabelsDistinct": distinct, "thoughtIndependent": independent],
        "details": ["sourceLabels": [external[1],thought[1]], "speakerLabels": [external[2],thought[2]],
                    "togglePresses": 2, "thoughtsAfterDeletion": survivors.count]
    ]
    print(String(decoding: try JSONSerialization.data(withJSONObject: record, options: .sortedKeys), as: UTF8.self))
}
