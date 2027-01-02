import Core
import CryptoKit
import Foundation
import Storage
import Testing
@testable import Intelligence
@testable import SoundLens

private enum CheckFailed: Error { case configuration, check }

/// Avoid diagnostic expansions of macro arguments for every sensitive assertion.
private func requireSafe(_ condition: Bool) throws {
    guard condition else { throw CheckFailed.check }
}

private func measurement(_ data: [String: Any]) throws {
    let bytes = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
    print("CANARY " + String(decoding: bytes, as: UTF8.self))
}

private func occurrences(_ values: [String], in bytes: Data) -> Int {
    let encodings: [String.Encoding] = [.utf8, .utf16LittleEndian, .utf16BigEndian]
    return values.filter { value in
        encodings.contains { encoding in
            guard let marker = value.data(using: encoding) else { return false }
            return bytes.range(of: marker) != nil
        }
    }.count
}

private func spokenUnit(_ library: Library, root: URL) async throws -> Entry {
    // Generate a new speech clip locally, with no microphone or tap permission.
    let clip = root.appendingPathComponent("fixture.aiff")
    let say = Process()
    say.executableURL = URL(filePath: "/usr/bin/say")
    say.arguments = ["-v", "Samantha", "-o", clip.path, "Today we are planting tomatoes."]
    try say.run()
    say.waitUntilExit()
    try requireSafe(say.terminationStatus == 0)
    let audio = try AudioFiles(root: root)
    let controller = SessionController(library: library, folder: audio.url)
    await controller.start(.file(clip), locale: "en-US", retain: false, realtime: false)
    for await state in controller.updates where state.phase == .idle { break }
    guard let session = await controller.snapshot.session,
          try library.sessions().contains(where: { $0.id == session && $0.state == "saved" && !$0.retain }),
          let row = try library.timeline(session: session).first(where: { $0.kind == "external" }),
          !row.text.isEmpty, try FileManager.default.contentsOfDirectory(atPath: audio.url.path).isEmpty
    else { throw CheckFailed.check }
    return row
}

// Only App/canary.py supplies a unique, loopback-only service and a disposable account.
// Successful assertions emit counts and a one-run digest of synthetic speech output.
@MainActor
@Test(.enabled(if: ProcessInfo.processInfo.environment["SOUNDLENS_CANARY_ID"] != nil))
func canaryWorkflow() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let port = UInt16(env["SOUNDLENS_CANARY_PORT"] ?? ""), port > 0,
          let nonce = UUID(uuidString: env["SOUNDLENS_CANARY_ID"] ?? ""),
          let phase = env["SOUNDLENS_CANARY_PHASE"],
          ["save","reopen","audit","remove"].contains(phase) else { throw CheckFailed.configuration }
    let endpoint = "http://127.0.0.1:\(port)/canary/\(nonce.uuidString)"
    let provider = Provider(mode: .local, endpoint: endpoint, model: "canary-fixture")
    if phase == "remove" {
        let existing = try Credentials.load(endpoint)
        if let existing {
            try requireSafe(existing.hasPrefix("SoundLensFixture-"))
            try await PrivacyGateway().forgetKey(for: provider)
        }
        try measurement(["removed": existing != nil && (try Credentials.load(endpoint)) == nil])
        return
    }
    let suite = "org.soundlens.canary." + nonce.uuidString
    let prefs = try #require(UserDefaults(suiteName: suite))
    defer { prefs.removePersistentDomain(forName: suite) }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let root = folder.appendingPathComponent("Library")
    let library = try Library(root: root)
    let raw = "TranscriptMarker" + nonce.uuidString
    let thought = "ThoughtMarker" + nonce.uuidString
    try library.begin(session: "private", segment: "part", retain: false)
    try library.openSource(session: "private", source: "external", epoch: 1, kind: "external", at: 0, thought: false)
    try library.append(session: "private", source: "external", event: "raw", start: 1, end: 2, text: raw)
    try library.closeSource(source: "external", at: 3)
    try library.openSource(session: "private", source: "thought", epoch: 2, kind: "mic", at: 4, thought: true)
    try library.append(session: "private", source: "thought", event: "mind", start: 5, end: 6, text: thought)
    try library.finish(session: "private", at: 7, incomplete: false)
    let privateRows = try library.timeline(session: "private")
    try requireSafe(privateRows.contains { $0.text == raw } && privateRows.contains { $0.text == thought })

    let ai = Assistant(library: library, preferences: prefs)
    ai.draft = provider
    func idle() async throws {
        for _ in 0..<500 where ai.busy { try await Task.sleep(for: .milliseconds(20)) }
        try requireSafe(!ai.busy)
    }
    if phase == "save" {
        try requireSafe(try Credentials.load(endpoint) == nil)
        let disposable = "SoundLensFixture-" + UUID().uuidString
        ai.configure(key: disposable)
        try await idle()
        try requireSafe(ai.active && (try Credentials.load(endpoint)) == disposable)
        ai.test()
        try await idle()
        try requireSafe(ai.status.contains("succeeded"))
        try measurement(["saved": true])
        return
    }
    guard let credential = try Credentials.load(endpoint), credential.hasPrefix("SoundLensFixture-")
    else { throw CheckFailed.configuration }
    ai.configure(key: nil)
    try await idle()
    try requireSafe(ai.active && !ai.thoughts)
    if phase == "reopen" {
        ai.test()
        try await idle()
        let visible = ai.status == GatewayError.rejected(401).errorDescription
        try requireSafe(visible)
        ai.test()
        try await idle()
        try requireSafe(ai.status == GatewayError.rejected(307).errorDescription)
        let unit = try await spokenUnit(library, root: root)
        ai.analyze(unit.session, id: unit.id)
        try await idle()
        let knowledge = try library.timeline(session: unit.session).filter { $0.kind == "knowledge" }
        try requireSafe(knowledge.count == 1 && knowledge[0].parent == unit.id && knowledge[0].text == unit.text)
        let digest = SHA256.hash(data: Data(unit.text.utf8)).map { String(format: "%02x",$0) }.joined()
        try measurement(["visible": visible, "syntheticUnitDigest": digest, "inputID": unit.id])
    }
    if phase == "audit" {
        // Grant at enqueue, revoke before dispatch. The loopback recorder must remain empty.
        let gateway = PrivacyGateway()
        let epoch = try await gateway.configure(provider)
        let token = try await gateway.grant(generation: epoch, session: "private", ids: ["thought"], thoughts: true)
        await gateway.disable()
        let input = Input(id: "thought", session: "private", thought: true, text: thought)
        do {
            _ = try await gateway.analyze(grant: token, inputs: [input], instruction: Grounded.instruction)
            throw CheckFailed.check
        } catch GatewayError.permission {}
    }
    ai.disable()
    try await idle()
    try requireSafe(!ai.active)
    let resources = Resources()
    let path = folder.appendingPathComponent("diagnostics.json")
    try resources.diagnostics().write(to: path, options: .atomic)
    let diagnostics = try Data(contentsOf: path)
    let fields = try JSONSerialization.jsonObject(with: diagnostics) as? [String:Any]
    let metrics = (fields?["peakRSSBytes"] as? Int ?? 0) > 0 && fields?["thermalState"] is Int
    let diagnosticLeaks = occurrences([credential,raw,thought], in: diagnostics)
    try requireSafe(metrics && diagnosticLeaks == 0)
    let archive = folder.appendingPathComponent("library.zip")
    try library.backup(to: archive)
    let control = try library.export(session: "private", format: .json)
    try requireSafe(occurrences([raw,thought], in: control) == 2)
    var exports = 0
    for session in try library.sessions() {
        for format in ExportFormat.allCases {
            let url = folder.appendingPathComponent("export-\(exports)." + format.rawValue)
            try library.export(session: session.id, format: format).write(to: url)
            exports += 1
        }
    }
    try library.forget(session: "private", includingThoughts: true)
    try library.restore(from: archive)
    let restored = try Library(root: root)
    let remaining = try restored.timeline(session: "private").count
    try requireSafe(remaining == 0)
    var files = 0
    var leaks = occurrences([credential], in: prefs.data(forKey: "provider") ?? Data())
    func scanFiles() throws {
        guard let listing = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        else { throw CheckFailed.check }
        for case let file as URL in listing where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            leaks += occurrences([credential], in: try Data(contentsOf: file))
            files += 1
        }
    }
    try scanFiles()
    try requireSafe(files >= exports + 4 && leaks == 0)
    try measurement(["phase":phase, "files":files, "exports":exports, "leaks":leaks,
                     "rows":remaining, "metrics":metrics, "diagLeaks":diagnosticLeaks])
}
