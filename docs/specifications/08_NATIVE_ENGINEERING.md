# Native engineering
E01. Swift 6 strict concurrency, macOS26+, Apple Silicon first; one app target plus local Swift package Core, Audio, Intelligence, Storage. Core defines value types/protocols; feature targets depend on Core; composition root injects implementations; no cycles. SwiftUI Observation/MainActor projections; SessionController actor owns session; generations guard reentrancy, source leases and stale callbacks. Bounded realtime ring separate from actors, writer/ASR/persistence/AI tasks cancellable and independently supervised. No blocking/allocation/SQL/network in callback.
Native APIs: Core Audio Process Tap, AVAudioEngine, SpeechAnalyzer, NLTokenizer, URLSession, Keychain, CryptoKit, OSLog; GRDB pinned. Verify actual SDK and entitlement requirements before implementation. Xcode/SPM, Swift Testing/XCTest/XCUITest; lock dependencies/license audit. No mandatory Python/Electron/TCA/microservices/cross-language rewrite. Proposed folders App, Packages/SoundLensCore/Sources/{Core,Audio,Intelligence,Storage}, Tests, Benchmarks, docs; adapt to repository. Tests: strict concurrency build, dependency cycles, cancellation/race/property tests, real hardware capture.

## Proposed Swift contracts (design only)
```swift
struct SourceLease: Sendable { let epoch: UInt64; let generation: UInt64 }
enum CaptureIntent: Sendable { case start, pause, resume, stop, segment, thought }
struct StableUnit: Sendable { let id: String; let epoch: UInt64; let startNS: Int64; let endNS: Int64; let original: String }
protocol CaptureControl: Sendable {
    func acquire() async throws -> SourceLease
    func release(_ lease: SourceLease) async
}
protocol TranscriptStore: Sendable {
    func commit(_ unit: StableUnit) async throws
}
protocol SessionCommands: Sendable {
    func handle(_ intent: CaptureIntent) async throws
}
protocol AnalysisGateway: Sendable {
    func analyze(requestID: String, consentGeneration: UInt64) async throws
}
```
These are seams, not Apple API wrappers or complete implementations. Actor reentrancy: recheck generation after every await before mutation. Realtime ring uses preallocated owned buffers and explicit producer/consumer lifetime; do not pass borrowed callback pointers across tasks. MainActor UI consumes coalesced immutable snapshots. Compile with Swift 6 strict concurrency; no blanket unchecked Sendable. Dependency injection at composition root, no global mutable singleton.
