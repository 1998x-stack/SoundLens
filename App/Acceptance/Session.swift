import AppKit
import AVFoundation
import Core
import Foundation
import MachO
import Storage
import SwiftUI
import Synchronization
import Vision

private enum Check: Error { case fixture, session, panel, menu, frames, model, recognition }

private final class Requests: URLProtocol, @unchecked Sendable {
    static let count = Atomic<Int>(0)
    override class func canInit(with request: URLRequest) -> Bool {
        if let scheme = request.url?.scheme, ["http","https"].contains(scheme) {
            count.wrappingAdd(1, ordering: .relaxed)
        }
        return false
    }
}

private func emit(_ record: [String:Any]) throws {
    print(String(decoding: try JSONSerialization.data(withJSONObject: record, options: .sortedKeys), as: UTF8.self))
}

@MainActor private func matchesMenu(_ symbol: String) -> Bool {
    guard let expected = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.tiffRepresentation
    else { return false }
    func matches(_ node: NSView) -> Bool {
        if let button = node as? NSStatusBarButton { return button.image?.tiffRepresentation == expected }
        return node.subviews.contains { matches($0) }
    }
    return NSApp.windows.compactMap(\.contentView).contains { matches($0) }
}

// Read only the isolated app's settings view. No desktop recording or text leaves the process.
@MainActor private func noAuxiliarySelected(_ model: Model) throws -> Bool {
    let host = NSHostingView(rootView: SettingsPane(model: model).frame(width: 800, height: 900)
        .background(Color.white).environment(\.colorScheme, .light))
    host.frame = NSRect(x: 0, y: 0, width: 800, height: 900)
    let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Check.panel }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let image = rep.cgImage else { throw Check.panel }
    let read = VNRecognizeTextRequest()
    read.recognitionLevel = .accurate
    read.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([read])
    let labels = (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    return labels.contains("No auxiliary model is installed")
}

private func modelFiles() throws -> Int {
    var count = 0
    for root in [URL.cachesDirectory, URL.applicationSupportDirectory] where FileManager.default.fileExists(atPath: root.path) {
        var failed = false
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
            errorHandler: { _, _ in failed = true; return false }) else { throw Check.model }
        for case let path as URL in walk {
            if ["safetensors","gguf","mlmodel","mlmodelc","mlpackage","onnx","pt","bin"].contains(path.pathExtension.lowercased())
                || path.lastPathComponent.lowercased().contains("huggingface") { count += 1 }
        }
        if failed { throw Check.model }
    }
    return count
}

private func auxLibraries() -> Int {
    (0..<_dyld_image_count()).compactMap { _dyld_get_image_name($0) }.filter { pointer in
        let name = String(cString: pointer).lowercased()
        return ["huggingface","whisper","onnxruntime","transformers","libtorch","ggml","mlxswift"].contains { name.contains($0) }
    }.count
}

// The first channel repeats licensed speech. The second contains an exact,
// low-amplitude monotonic frame counter spanning all segment and CAF boundaries.
private func counted(_ fixture: URL, _ root: URL, frames: Int) throws -> URL {
    let url = root.appendingPathComponent("counter.caf")
    let file = try AVAudioFile(forReading: fixture)
    guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
          let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length)),
          let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 2),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(frames)),
          let samples = buffer.floatChannelData, let speech = source.floatChannelData?[0] else { throw Check.fixture }
    try file.read(into: source)
    guard source.frameLength > 0 else { throw Check.fixture }
    buffer.frameLength = UInt32(frames)
    for i in 0..<frames {
        samples[0][i] = speech[i % Int(source.frameLength)]
        samples[1][i] = Float(i + 1) / 4_294_967_296
    }
    let output = try AVAudioFile(forWriting: url, settings: format.settings)
    try output.write(from: buffer)
    output.close()
    return url
}

@MainActor func exercise(_ model: Model, root: URL, fixture: URL) async throws {
    do { try await run(model, root: root, fixture: fixture) }
    catch let error as Check {
        print("Acceptance failed at \(error)")
        throw error
    }
}
@MainActor private func run(_ model: Model, root: URL, fixture: URL) async throws {
    alarm(90)
    let phase = fixture.lastPathComponent
    let identifier = "org.soundlens.acceptance.session"
    let defaults = UserDefaults.standard.persistentDomain(forName: identifier) ?? [:]
    let existing = ["language","provider","bindings","shifted","disableShortcuts","auxiliaryModel"].filter { defaults[$0] != nil }
    // Inspect only the dedicated test container. Avoid reading host caches or preferences.
    guard Bundle.main.bundleIdentifier == identifier, existing.isEmpty,
          URL.applicationSupportDirectory.pathComponents.contains(identifier),
          URL.cachesDirectory.pathComponents.contains(identifier),
          let clip = Bundle.main.url(forResource: "fixture", withExtension: "flac"),
          model.sessions.isEmpty, !model.ai.active, model.live.phase == .idle, model.locale == "en-US",
          try modelFiles() == 0, auxLibraries() == 0, URLProtocol.registerClass(Requests.self)
    else { throw Check.fixture }
    defer { URLProtocol.unregisterClass(Requests.self) }
    try await Task.sleep(for: .milliseconds(500))
    guard matchesMenu("waveform.circle"), !matchesMenu("record.circle.fill") else { throw Check.menu }
    let frames = 16_000 * 36
    let extended = phase == "second"
    model.retain = extended
    model.start(try extended ? counted(clip, root, frames: frames) : clip)
    for _ in 0..<500 where model.live.phase != .recording || model.live.elapsed == 0 {
        try await Task.sleep(for: .milliseconds(40))
    }
    print("phase=\(model.live.phase.rawValue) elapsed=\(model.live.elapsed) recordingSymbol=\(matchesMenu("record.circle.fill")) idleSymbol=\(matchesMenu("waveform.circle"))")
    for _ in 0..<40 where !matchesMenu("record.circle.fill") {
        try await Task.sleep(for: .milliseconds(25))
    }
    guard let session = model.live.session, model.live.phase == .recording, model.live.elapsed > 0,
          let source = try model.library.sources().first, source.kind == "external",
          let panel = model.panel, panel.isVisible, matchesMenu("record.circle.fill") else { throw Check.session }
    let activeLibraries = auxLibraries()
    let activeFiles = try modelFiles()
    if extended { try await panels(model, panel, session, source, frames) }
    for _ in 0..<500 where model.live.phase != .idle { try await Task.sleep(for: .milliseconds(40)) }
    let timeline = try model.library.timeline(session: session)
    let finals = timeline.filter { $0.kind == "external" }.count
    guard model.live.phase == .idle, model.live.notice.isEmpty, finals > 0,
          try model.library.sessions().first?.state == "saved" else { throw Check.recognition }
    try await Task.sleep(for: .milliseconds(500))
    guard matchesMenu("waveform.circle"), !matchesMenu("record.circle.fill") else { throw Check.menu }
    let none = try noAuxiliarySelected(model)
    try emit(["finished": true, "phase": phase, "selection": none ? "None" : "Unknown", "finals": finals,
              "http": Requests.count.load(ordering: .acquiring), "provider": model.ai.active,
              "preferenceKeys": existing.count, "modelFiles": max(activeFiles, try modelFiles()),
              "auxLibraries": max(activeLibraries, auxLibraries())])
    alarm(0)
}

@MainActor private func panels(_ model: Model, _ panel: NSPanel, _ session: String, _ source: SourceInfo, _ frames: Int) async throws {
    let before = try model.library.timeline(session: session).filter { $0.kind == "segment" }.count
    model.hotkeys.model = model
    model.hotkeys.accept(2, down: true)
    model.hotkeys.accept(2, down: false)
    var times: [Int64] = []
    var sessions = Set<String>()
    var observedSizes = Set<Int>()
    func sample() throws {
        guard let id = model.live.session, model.live.phase == .recording else { throw Check.session }
        times.append(model.live.elapsed)
        sessions.insert(id)
    }
    for mode in [Model.RecorderMode.compact, .captions, .focus, .compact] {
        model.display(mode)
        try await Task.sleep(for: .milliseconds(350))
        guard model.recorderMode == mode, panel.isVisible, panel.frame.size == mode.size else { throw Check.panel }
        observedSizes.insert(Int(panel.frame.height))
        try sample()
        if mode == .focus {
            model.open(activate: false)
            try await Task.sleep(for: .milliseconds(400))
            guard let window = model.window, window.isVisible, model.selection == session,
                  model.rows.contains(where: { $0.kind == "segment" && $0.session == session }) else { throw Check.panel }
            try sample()
            window.orderOut(nil)
            model.show()
        }
    }
    let prior = times.last ?? 0
    panel.orderOut(nil)
    let hidden = ContinuousClock.now
    var indicators = 0
    while .now - hidden < .seconds(30) {
        try await Task.sleep(for: .milliseconds(250))
        try sample()
        guard !panel.isVisible, matchesMenu("record.circle.fill"), !matchesMenu("waveform.circle") else { throw Check.menu }
        indicators += 1
    }
    let seconds = (ContinuousClock.now - hidden).components.seconds
    model.show()
    try sample()
    guard panel.isVisible, indicators > 0, seconds >= 30, model.live.elapsed - prior >= 29_000_000_000 else { throw Check.panel }
    for _ in 0..<500 where model.live.phase != .idle { try await Task.sleep(for: .milliseconds(40)) }
    let sources = try model.library.sources()
    let rows = try model.library.timeline(session: session)
    let segments = rows.filter { $0.kind == "segment" }.sorted { $0.start < $1.start }
    let gaps = rows.filter { $0.kind == "gap" }.count
    let chunks = try model.files.chunks(source.id)
    var received = 0, mismatches = 0
    for url in chunks {
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.channelCount == 2,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length)),
              let counter = buffer.floatChannelData?[1] else { throw Check.frames }
        try file.read(into: buffer)
        for i in 0..<Int(buffer.frameLength) {
            received += 1
            if counter[i] != Float(received) / 4_294_967_296 { mismatches += 1 }
        }
    }
    let regressions = zip(times,times.dropFirst()).filter { $1 < $0 }.count
    guard before == 1, segments.count == 2, segments[0].end == segments[1].start,
          segments[1].start > 0, segments[1].start < segments[1].end, sources.count == 1,
          sources.first?.id == source.id, sessions == [session], regressions == 0,
          observedSizes.count == 3, gaps == 0, received == frames, mismatches == 0 else { throw Check.frames }
    try emit(["test":"T-P04-3","observed":["newSegments":segments.count-before,"sourceRestarts":sources.count-1,
              "epochChanged":sources.first?.id != source.id,"lostFrames":frames-received],
              "details":["boundaryNS":segments[1].start,"sequentialFrames":received,"mismatches":mismatches,"chunks":chunks.count]])
    try emit(["test":"T-U01-1","observed":["sharedSessionIDs":sessions.count,"timerRegressions":regressions,
              "sourceRestarts":sources.count-1],"details":["heights":observedSizes.sorted(),"elapsedNS":Array(times.prefix(5))]])
    try emit(["test":"T-U02-2","observed":["menuRecording":indicators > 0,"sourceRestarts":sources.count-1,
              "unaccountedGaps":gaps],"details":["hiddenSeconds":seconds,"menuImageChecks":indicators,"frames":received]])
}
