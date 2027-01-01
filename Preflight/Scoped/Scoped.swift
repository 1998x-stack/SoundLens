import AppKit
import AVFoundation

private actor Meter {
    var levels = 0
    var active = 0
    func receive(_ event: AudioEpoch.Event) {
        if case let .level(value) = event {
            levels += 1
            if value > 0 { active += 1 }
        }
    }
}

@main private enum Scoped {
    @MainActor static func main() async {
        if CommandLine.arguments.dropFirst().elementsEqual(["--idle"]) { print("idle launch"); return }
        guard CommandLine.arguments.dropFirst().elementsEqual(["--scoped-tone"]) else { exit(64) }
        setbuf(stdout, nil)
        umask(0o077)
        alarm(100)
        _ = NSApplication.shared
        do {
            try await trial()
            print("PASS scoped tone")
        } catch {
            if let problem = error as? AudioFault { print("FAIL", problem.localizedDescription) }
            else { print("FAIL code", (error as NSError).code) }
            exit(1)
        }
    }

    static func trial() async throws {
        let child = Process()
        let command = Pipe(), status = Pipe()
        child.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Tone")
        child.arguments = ["--output-fixture"]
        child.standardInput = command
        child.standardOutput = status
        try child.run()
        let trigger = command.fileHandleForWriting
        defer {
            try? trigger.close()
            child.waitUntilExit()
        }
        guard status.fileHandleForReading.availableData == Data("ready\n".utf8), child.isRunning
        else { throw AudioFault.device }
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("chunks")
        let meter = Meter()
        let epoch = AudioEpoch(source: .process(child.processIdentifier), locale: "en-US", folder: folder) {
            await meter.receive($0)
        }
        print("muted child ready, starting process-only epoch")
        try await epoch.start()
        print("started, checking child")
        guard child.isRunning else { throw AudioFault.device }
        try trigger.write(contentsOf: Data([1]))
        try await Task.sleep(for: .seconds(2))
        let duration = try await epoch.stop()
        let played = status.fileHandleForReading.availableData == Data("playing\n".utf8)
        let verified = try AudioEpoch.chunks(in: folder).count
        let total = await meter.levels
        let nonzero = await meter.active
        print("durationNS=\(duration) measurements=\(total) signal=\(nonzero) sealed=\(verified) childPlayed=\(played)")
        guard child.isRunning, played, duration > 0, nonzero > 0, verified > 0 else { throw AudioFault.device }
    }
}
