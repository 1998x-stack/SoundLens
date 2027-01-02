import Foundation

private actor Observation {
    let start = ContinuousClock.now
    var partial: Double?
    var stable: Double?
    var units = [String]()
    var closed = false
    var failed = false
    var elapsed: Double {
        let value = start.duration(to: .now).components
        return Double(value.seconds) + Double(value.attoseconds) / 1e18
    }
    func record(_ event: AudioEpoch.Event) {
        switch event {
        case .failure: failed = true; closed = true
        case .endOfFile: closed = true
        case let .partial(_,_,text):
            if !text.isEmpty && partial == nil { partial = elapsed }
        case let .final(_,_,text):
            if !text.isEmpty {
                if stable == nil { stable = elapsed }
                units.append(text)
            }
        case .level: break
        }
    }
    func summary() throws -> Data {
        var usage = rusage()
        guard !failed, let partial, let stable, !units.isEmpty,
              getrusage(RUSAGE_SELF, &usage) == 0 else { throw CocoaError(.fileReadUnknown) }
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        return try JSONSerialization.data(withJSONObject: [
            "firstPartial": partial, "firstFinal": stable, "elapsed": elapsed,
            "cpu": cpu, "peakBytes": usage.ru_maxrss, "text": units.joined(separator: " ")
        ])
    }
}

@main private enum Trial {
    static func main() async throws {
        alarm(90)
        umask(0o077)
        let args = CommandLine.arguments
        guard args.count == 3 else { exit(64) }
        let observation = Observation()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stream = AudioEpoch(source: .file(URL(filePath: args[1])), locale: "en-US", folder: folder) {
            await observation.record($0)
        }
        try await stream.start()
        while !(await observation.closed) { try await Task.sleep(for: .milliseconds(10)) }
        _ = try await stream.stop()
        try await observation.summary().write(to: URL(filePath: args[2]), options: .withoutOverwriting)
    }
}
