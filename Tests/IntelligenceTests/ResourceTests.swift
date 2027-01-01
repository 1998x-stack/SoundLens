import Foundation
import Testing
@testable import SoundLens

@MainActor @Test func resourceHysteresis() async throws {
    let monitor = Resources()
    var events = [Resources.State]()
    monitor.update = { events.append($0) }
    monitor.receive(constrained: true, critical: false)
    monitor.receive(constrained: true, critical: true)
    monitor.receive(constrained: false, critical: false, stability: .milliseconds(1))
    monitor.receive(constrained: false, critical: true)
    try await Task.sleep(for: .milliseconds(25))
    #expect(monitor.state == .critical)
    monitor.receive(constrained: false, critical: false, stability: .milliseconds(5))
    #expect(monitor.state == .recovery)
    try await Task.sleep(for: .milliseconds(80))
    #expect(events == [.constrained,.critical,.recovery,.critical,.recovery,.normal])
    let data = try monitor.diagnostics()
    let rows = try #require(try JSONSerialization.jsonObject(with: data) as? [String:Any])
    #expect(Set(rows.keys) == ["schema","thermalState","transitions","budget","peakRSSBytes"])
    #expect((rows["peakRSSBytes"] as? Int ?? 0) > 0)
}
