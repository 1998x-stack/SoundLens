import Foundation
import Observation
import os

@MainActor @Observable final class Resources {
    enum State: String, Codable { case normal, constrained, critical, recovery }
    private(set) var state = State.normal
    private(set) var transitions = 0
    private var warning = false
    private var critical = false
    private var recovery: Task<Void, Never>?
    private var source: DispatchSourceMemoryPressure?
    private let signs = OSSignposter(subsystem: "org.soundlens.desktop", category: "Budget")
    var update: ((State) -> Void)?

    func start() {
        guard source == nil else { return }
        let monitor = DispatchSource.makeMemoryPressureSource(eventMask: [.warning,.critical,.normal], queue: .main)
        source = monitor
        monitor.setEventHandler { [weak self] in
            guard let self else { return }
            guard let flags = source?.data else { return }
            memory(warning: flags.contains(.warning), critical: flags.contains(.critical))
        }
        monitor.activate()
        for name in [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(observe), name: name, object: nil)
        }
        observe()
    }

    func memory(warning: Bool, critical: Bool) {
        self.warning = warning
        self.critical = critical
        observe()
    }

    @objc private func observe() {
        let info = ProcessInfo.processInfo
        receive(constrained: warning || info.thermalState == .serious || info.isLowPowerModeEnabled,
                critical: critical || info.thermalState == .critical)
    }

    func receive(constrained: Bool, critical: Bool, stability: Duration = .seconds(30)) {
        recovery?.cancel()
        if critical { transition(.critical) }
        else if constrained { transition(.constrained) }
        else if state != .normal {
            transition(.recovery)
            recovery = Task { [weak self] in
                do { try await Task.sleep(for: stability) } catch { return }
                if !Task.isCancelled { self?.transition(.normal) }
            }
        }
    }

    private func transition(_ next: State) {
        guard next != state else { return }
        transitions += 1
        state = next
        signs.emitEvent("Budget changed", "\(next.rawValue, privacy: .public)")
        update?(next)
    }

    // Explicit allowlist. No content, paths, network data, credentials or IDs.
    func diagnostics() throws -> Data {
        struct Summary: Encodable {
            let schema, thermalState, peakRSSBytes, transitions: Int
            let budget: State
        }
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw CocoaError(.fileReadUnknown) }
        return try JSONEncoder().encode(Summary(schema: 1, thermalState: ProcessInfo.processInfo.thermalState.rawValue,
            peakRSSBytes: Int(usage.ru_maxrss), transitions: transitions, budget: state))
    }
}
