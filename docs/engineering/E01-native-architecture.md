# E01 — Native modular architecture

Status: Accepted, 2027-01-01.

## Interview QA
Question: Which minimal native engineering architecture implements the prior 28 decisions?
Alternatives: A single SwiftUI target; B SwiftUI/AppKit modular monolith; C TCA; D Swift/Rust/C++ hybrid; D+ native Swift, modular monolith, Actor concurrency, minimal dependencies.
Answer: D+ — 原生 Swift + 模块化单体 + Actor 并发 + 最小依赖。

## Consequences
Swift 6 strict concurrency, macOS 26+ and Apple Silicon first, SwiftUI/AppKit NSPanel, Observation and MainActor UI projections. One app target and local Swift package with Core, Audio, Intelligence and Storage targets; composition root injects implementations, no cyclic dependencies. SessionController actor owns session state; orthogonal source/ASR/AI/window states; actor reentrancy guarded by generations. Realtime callback uses preallocated bounded buffer, no blocking, allocation, SQL or network. Separate audio writer, ASR, persistence and optional AI tasks with bounded queues, cancellation and explicit gaps/failure. Core Audio Process Tap, AVAudioEngine, SpeechAnalyzer, optional auxiliary ASR, NLTokenizer, SQLite/GRDB, URLSession, Keychain, CryptoKit, OSLog. OpenAI-compatible provider with configurable model and synthetic connectivity test; no key required for unauthenticated local endpoints. Xcode/SPM, Swift Testing/XCTest/XCUITest, pinned dependencies and license audit. No mandatory Python, Electron, TCA, microservices or cross-language rewrite. Preserve all prior ADRs. API availability, language assets, build and performance remain untested.
