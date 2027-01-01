import AppKit
import AVFoundation
import Carbon.HIToolbox
import NaturalLanguage
import Speech
import SQLite3
import SwiftUI
import os

private enum Problem: Error {
    case panel, shortcut, tokenizer, sqlite, speech
}

@MainActor private func ui() throws {
    _ = NSApplication.shared
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let panel = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 220, height: 52),
        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    defer { panel.close() }
    panel.level = .floating
    panel.contentView = NSHostingView(rootView: Text("SoundLens • SDK check"))
    panel.setAccessibilityLabel("SoundLens SDK check")
    panel.center()
    panel.orderFrontRegardless()
    panel.displayIfNeeded()
    guard panel.isVisible, !panel.isKeyWindow,
          let front, front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
          panel.accessibilityLabel() == "SoundLens SDK check"
    else { throw Problem.panel }
    panel.orderOut(nil)
    guard !panel.isVisible else { throw Problem.panel }
    print("NSPanel SwiftUI visible, label read back, focus preserved, hidden")
    print("AX trusted=\(AXIsProcessTrusted()) VoiceOver=\(NSWorkspace.shared.isVoiceOverEnabled) reduceMotion=\(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)")
    var ref: EventHotKeyRef?
    let modifiers = UInt32(controlKey | optionKey | shiftKey)
    let keyID = EventHotKeyID(signature: 0x534c5052, id: 1)
    let registered = RegisterEventHotKey(UInt32(kVK_ANSI_9), modifiers, keyID,
                                         GetApplicationEventTarget(), 0, &ref)
    guard registered == noErr, let ref, UnregisterEventHotKey(ref) == noErr else {
        print("shortcut registration=\(registered)")
        throw Problem.shortcut
    }
    print("Control-Option-Shift-9 registered and unregistered")
}

private func search() throws {
    func normalize(_ text: String) -> String {
        let tokenizer = NLTokenizer(unit: .word)
        let text = text.precomposedStringWithCanonicalMapping.lowercased()
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex)
            .map { String(text[$0]) }.joined(separator: " ")
    }
    let query = normalize("SWIFT 语音")
    let content = normalize("Swift 语音识别")
    guard query.contains("swift"), query.contains("语音") else { throw Problem.tokenizer }
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    guard sqlite3_open(":memory:", &db) == SQLITE_OK,
          sqlite3_exec(db, "CREATE VIRTUAL TABLE sample USING fts5(body)", nil, nil, nil) == SQLITE_OK
    else { throw Problem.sqlite }
    func prepare(_ sql: String, binding value: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw Problem.sqlite }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, value, -1, transient) == SQLITE_OK else {
            sqlite3_finalize(stmt)
            throw Problem.sqlite
        }
        return stmt
    }
    let insert = try prepare("INSERT INTO sample VALUES (?), ('unrelated')", binding: content)
    defer { sqlite3_finalize(insert) }
    guard sqlite3_step(insert) == SQLITE_DONE else { throw Problem.sqlite }
    let select = try prepare("SELECT rowid,bm25(sample) FROM sample WHERE sample MATCH ? ORDER BY 2",
                             binding: query)
    defer { sqlite3_finalize(select) }
    guard sqlite3_step(select) == SQLITE_ROW, sqlite3_column_int(select, 0) == 1,
          sqlite3_column_double(select, 1) < 0,
          sqlite3_step(select) == SQLITE_DONE else { throw Problem.sqlite }
    print("NLTokenizer [\(query)] SQLite \(String(cString: sqlite3_libversion())) FTS5 BM25 rows=1")
}

private func transcribe(_ module: SpeechTranscriber, url: URL) async throws {
    let analyzer = SpeechAnalyzer(modules: [module])
    let results = Task {
        var partial = 0, final = 0
        var firstPartial: ContinuousClock.Instant?
        for try await result in module.results {
            guard result.range.isValid, result.range.start.seconds >= 0 else { throw Problem.speech }
            if result.text.characters.isEmpty { continue }
            if result.isFinal {
                final += 1
            } else {
                partial += 1
                if firstPartial == nil { firstPartial = .now }
            }
        }
        return (partial, final, firstPartial)
    }
    defer { results.cancel() }
    let file = try AVAudioFile(forReading: url)
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
          let converter = AVAudioConverter(from: file.processingFormat, to: format)
    else { throw Problem.speech }
    let (stream, sink) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingOldest(8))
    defer { sink.finish() }
    try await analyzer.start(inputSequence: stream)
    var packets = 0
    let capacity = AVAudioFrameCount(format.sampleRate / 10)
    while true {
        try Task.checkCancellation()
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        else { throw Problem.speech }
        var conversionError: NSError?
        // The SDK 26 converter takes a Sendable closure. This file-only
        // conversion runs on a worker, outside any capture callback.
        let readError = OSAllocatedUnfairLock(initialState: Optional<Error>.none)
        let status = converter.convert(to: output, error: &conversionError) { requested, state in
            do {
                let remaining = file.length - file.framePosition
                guard remaining > 0 else {
                    state.pointee = .endOfStream
                    return nil
                }
                let count = min(requested, AVAudioFrameCount(clamping: remaining))
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)
                else { throw Problem.speech }
                try file.read(into: buffer)
                if buffer.frameLength > 0 {
                    state.pointee = .haveData
                    return buffer
                }
            } catch { readError.withLock { $0 = error } }
            state.pointee = .endOfStream
            return nil
        }
        if let failure = readError.withLock({ $0 }) { throw failure }
        if let conversionError { throw conversionError }
        guard status != .error else { throw Problem.speech }
        if output.frameLength > 0 {
            let duration = Double(output.frameLength) / format.sampleRate
            guard case .enqueued = sink.yield(AnalyzerInput(buffer: output)) else {
                throw Problem.speech
            }
            packets += 1
            try await Task.sleep(for: .seconds(duration))
        } else if status != .endOfStream {
            throw Problem.speech
        }
        if status == .endOfStream { break }
    }
    let finished = ContinuousClock.now
    sink.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    let (partial, final, firstPartial) = try await results.value
    let progressive = firstPartial.map { $0 < finished } ?? false
    print("stream Hz=\(format.sampleRate) buffers=\(packets) partialBeforeEOF=\(progressive)")
    print("speech synthetic partial=\(partial) final=\(final)")
    guard packets > 1, progressive, partial > 0, final > 0 else { throw Problem.speech }
}

private func speech() async throws {
    print("SpeechTranscriber available=\(SpeechTranscriber.isAvailable)")
    let installed = await SpeechTranscriber.installedLocales
    print("installed locale count=\(installed.count)")
    var completed = 0
    for requested in ["en-US", "zh-CN"] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: requested)) else {
            print("\(requested) BLOCKED unsupported")
            continue
        }
        let module = SpeechTranscriber(locale: locale, preset: .timeIndexedProgressiveTranscription)
        let status = await AssetInventory.status(forModules: [module])
        let local = installed.contains { $0.identifier == locale.identifier }
        print("\(requested) selected=\(locale.identifier) assets=\(status) inInstalledLocales=\(local)")
        guard local, SpeechTranscriber.isAvailable else {
            print("\(requested) BLOCKED local asset unavailable")
            continue
        }
        guard let url = Bundle.main.url(forResource: requested, withExtension: "aiff")
        else { throw Problem.speech }
        do {
            try await transcribe(module, url: url)
            completed += 1
        } catch {
            print("speech error \((error as NSError).domain) code=\((error as NSError).code)")
        }
    }
    guard completed == 2 else { throw Problem.speech }
}

@main
enum Probe {
    @MainActor static func main() async {
        setbuf(stdout, nil)
        alarm(60)
        do {
            try ui()
            try search()
            try await speech()
            print("synthetic SDK probe finished")
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }
}
