import AppKit
import Audio
import AVFoundation
import Core
import Storage
import SwiftUI
import UniformTypeIdentifiers

@main struct SoundLens: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        MenuBarExtra {
            if let model = delegate.model {
                Button("Show recorder") { model.show() }
                Button("Library and settings") { model.open() }
                Divider()
                if model.live.phase == .idle {
                    Button("New recording…") { model.show() }
                } else {
                    Button(model.live.phase == .paused ? "Resume" : "Pause") { model.pause() }
                    Button("Stop…") { model.confirmStop() }
                }
            }
            Divider()
            Button("Quit SoundLens") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            RecorderStatus(delegate: delegate)
        }
    }
}

private struct RecorderStatus: View {
    @ObservedObject var delegate: Delegate
    var body: some View {
        if let model = delegate.model, model.live.phase != .idle {
            Label(model.live.phase.rawValue, systemImage: "record.circle.fill")
        } else {
            Label("SoundLens", systemImage: "waveform.circle")
        }
    }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published var model: Model?
    var lock: Int32 = -1
    func applicationDidFinishLaunching(_ notification: Notification) {
        umask(0o077)
        do {
            let files = FileManager.default
            let smoke = CommandLine.arguments.contains("--smoke")
            let root = smoke ? files.temporaryDirectory.appendingPathComponent(UUID().uuidString) :
                URL.applicationSupportDirectory.appendingPathComponent("SoundLens")
            try files.createDirectory(at: root, withIntermediateDirectories: true)
            lock = Darwin.open(root.appendingPathComponent("instance").path, O_CREAT | O_RDWR, 0o600)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { NSApp.terminate(nil); return }
            try Library.removeInterruptedStages(in: root)
            let model = try Model(root: root)
            self.model = model
            if !smoke { model.installKeys() }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            model.show()
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sleeping),
                name: NSWorkspace.willSleepNotification, object: nil)
            if smoke && CommandLine.arguments.contains("--exercise") {
                let fixture = URL(filePath: CommandLine.arguments.last ?? "")
                Task {
                    do {
                        try await exercise(model, root: root, fixture: fixture)
                        if CommandLine.arguments.contains("--repeat-exercise") {
                            model.window?.orderOut(nil)
                            model.query = ""
                            model.display(.compact)
                            model.show()
                            try await exercise(model, root: root, fixture: fixture)
                        }
                        try files.removeItem(at: root)
                        exit(0)
                    } catch {
                        try? files.removeItem(at: root)
                        print("UI exercise failed: \(String(describing: type(of: error)))")
                        exit(4)
                    }
                }
            } else if smoke {
                DispatchQueue.main.asyncAfter(deadline: .now()+1) {
                    guard model.panel?.isVisible == true, model.panel?.isKeyWindow == false,
                          front == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                          model.live.phase == .idle, model.sessions.isEmpty else { exit(2) }
                    model.panel?.orderOut(nil)
                    model.open(activate: false)
                    guard model.window?.isVisible == true else { exit(3) }
                    try? files.removeItem(at: root)
                    print("SoundLens launch OK, panel visible and non-key, foreground unchanged, library visible, idle")
                    exit(0)
                }
            }
        } catch {
            if CommandLine.arguments.contains("--smoke") { exit(1) }
            let alert = NSAlert()
            alert.messageText = "SoundLens could not open the library"
            alert.informativeText = "Check free space and permissions. Keep the database and deletion ledger together. The library was not reset."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    @objc func sleeping() {
        if let model { model.ai.disable(); Task { await model.control.interrupt("Recording ended because this Mac went to sleep.") } }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { model?.clamp() }
    func applicationWillTerminate(_ notification: Notification) { model?.hotkeys.unregister() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.show()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.live.phase != .idle else { return .terminateNow }
        guard model.ask("Stop recording and quit?", "SoundLens will save the current session.") else { return .terminateCancel }
        Task {
            await model.control.stop()
            while await model.control.snapshot.phase != .idle { try? await Task.sleep(for: .milliseconds(80)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@MainActor @Observable final class Model {
    let library: Library
    let control: SessionController
    let files: AudioFiles
    let ai: Assistant
    let resources = Resources()
    var sessions = [SessionInfo]()
    var rows = [Entry]()
    var selection: String?
    var selectedEntry: Entry?
    var pendingEntry: String?
    var query = ""
    var live = LiveState()
    enum RecorderMode: CaseIterable {
        case compact, captions, focus

        var size: NSSize {
            switch self {
            case .compact: NSSize(width: 440, height: 114)
            case .captions: NSSize(width: 560, height: 162)
            case .focus: NSSize(width: 440, height: 324)
            }
        }
    }
    private(set) var recorderMode = RecorderMode.compact

    func display(_ mode: RecorderMode) {
        recorderMode = mode
        sizePanel()
    }
    var message = ""
    var working = false
    var panel: NSPanel?
    var window: NSWindow?
    var recovery = [SourceInfo]()
    var source = "Microphone"
    var locale = UserDefaults.standard.string(forKey: "language") ?? "en-US" {
        didSet {
            if !CommandLine.arguments.contains("--smoke") { UserDefaults.standard.set(locale, forKey: "language") }
        }
    }
    var retain = false
    let hotkeys = HotKeys()
    var shortcutsOn = !UserDefaults.standard.bool(forKey: "disableShortcuts") {
        didSet { UserDefaults.standard.set(!shortcutsOn, forKey: "disableShortcuts") }
    }
    var bindings = UserDefaults.standard.stringArray(forKey: "bindings") ?? ["R","N","T","P","S","B"]
    var shifted = UserDefaults.standard.bool(forKey: "shifted")
    var confirming = false
    var player: AVQueuePlayer?
    private var revision = 0
    private var loading: Task<Void,Never>?

    init(root: URL, preferences: UserDefaults = .standard,
         makeControl: (Library, URL) -> SessionController = { SessionController(library: $0, folder: $1) }) throws {
        library = try Library(root: root)
        files = try AudioFiles(root: root)
        ai = Assistant(library: library, preferences: preferences)
        control = makeControl(library, files.url)
        ai.refresh = { [weak self] in self?.refresh() }
        resources.update = { [weak self] state in
            guard let self else { return }
            ai.pressure = state != .normal
            if state == .critical {
                ai.disable()
                Task { await self.control.interrupt("Recording interrupted under critical system pressure.") }
            } else if state == .normal {
                ai.changed(ai.automatic)
            }
        }
        resources.start()
        let repaired = try library.recover()
        recovery = try files.reconcile(library.sources())
        if !repaired.isEmpty || !recovery.isEmpty { message = "Interrupted session found. Check incomplete recordings in the library." }
        sessions = try library.sessions()
        selection = sessions.first?.id
        refresh()
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { break }
                if live.phase == .idle && !working && !recovery.isEmpty {
                    do { recovery = try files.reconcile(library.sources()) }
                    catch { message = "Temporary audio cleanup failed. Inspect the library." }
                }
            }
        }
        Task { [weak self, control] in
            for await state in control.updates {
                guard let self else { break }
                let changed = live.revision != state.revision
                if live.session != state.session, let id = state.session { selection = id }
                live = state
                if let trace = state.trace, state.partial.rangeOfCharacter(from: .alphanumerics) != nil {
                    trace.mark(.main)
                }
                if changed {
                    ai.changed(state.session)
                    if state.phase == .idle && !working {
                        do { recovery = try files.reconcile(library.sources()) }
                        catch { message = "Temporary audio cleanup failed. Inspect the library." }
                    }
                    refresh()
                }
            }
        }
    }

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: false)
            p.isReleasedWhenClosed = false
            p.isMovableByWindowBackground = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.hidesOnDeactivate = false
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.setAccessibilityLabel("SoundLens recorder")
            p.contentView = NSHostingView(rootView: Recorder(model: self))
            panel = p
            sizePanel()
            if !p.setFrameUsingName("recorder") { p.center() }
            p.setFrameAutosaveName("recorder")
        }
        sizePanel()
        clamp()
        panel?.orderFrontRegardless()
    }

    func sizePanel() {
        guard let p = panel else { return }
        let top = p.frame.maxY
        p.setContentSize(recorderMode.size)
        p.setFrameTopLeftPoint(NSPoint(x: p.frame.minX, y: top))
        clamp()
    }

    func clamp() {
        guard let p = panel, let screen = p.screen ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        p.setFrameOrigin(NSPoint(x: max(area.minX, min(p.frame.minX, area.maxX - p.frame.width)),
                                 y: max(area.minY, min(p.frame.minY, area.maxY - p.frame.height))))
    }

    func open(activate: Bool = true) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 695),
                             styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            w.title = "SoundLens"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Workspace(model: self))
            w.center()
            w.setFrameAutosaveName("library")
            window = w
        }
        if activate {
            panel?.orderOut(nil)
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        } else { window?.orderFrontRegardless() }
        refresh()
    }

    func refresh() {
        revision += 1
        let expected = revision, scope = selection, term = query
        loading?.cancel()
        loading = Task {
            do {
                if !term.isEmpty { try await Task.sleep(for: .milliseconds(140)) }
                let data = try await Task.detached { [library] in
                    let list = try library.sessions()
                    let entries = try term.isEmpty ? scope.map { try library.timeline(session: $0) } ?? [] :
                        library.search(term)
                    return (list, entries)
                }.value
                guard revision == expected else { return }
                sessions = data.0
                rows = data.1
                if let id = pendingEntry { selectedEntry = NoteAccess.latest(rows).first { $0.id == id }; pendingEntry = nil }
                if let entry = selectedEntry, !rows.contains(entry) { selectedEntry = nil }
            } catch is CancellationError {} catch { message = "Could not read this library." }
        }
    }

    func start(_ file: URL? = nil, trace: LatencyTrace? = nil) {
        guard !working, live.phase == .idle else { return }
        guard resources.state != .critical else { message = "Critical system pressure. Try again later."; return }
        message = ""
        player?.pause()
        let input: AudioEpoch.Source = file.map { .file($0) } ?? (source == "Microphone" ? .microphone : .system)
        show()
        Task { await control.start(input, locale: locale, retain: retain, trace: trace) }
    }

    func pause() { Task { await control.pauseOrResume() } }
    func mark(_ bookmark: Bool = false) { Task { await control.mark(bookmark: bookmark) } }
    func thought() { Task { await control.toggleThought() } }
    func ask(_ title: String, _ info: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: "Confirm")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }
    func confirmStop() {
        guard !confirming else { return }
        confirming = true
        defer { confirming = false }
        if ask("Stop recording?", "Finish transcription and save this session to the local library.") {
            Task { await control.stop() }
        }
    }

    func choose(_ types: [UTType]) -> URL? {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = types
        return picker.runModal() == .OK ? picker.url : nil
    }
    func destination(_ name: String) -> URL? {
        let save = NSSavePanel()
        save.nameFieldStringValue = name
        return save.runModal() == .OK ? save.url : nil
    }
    func run(_ operation: @escaping @Sendable () async throws -> Void) {
        guard !working else { return }
        working = true
        message = ""
        Task {
            do {
                try await Task.detached { try await operation() }.value
                sessions = try library.sessions()
                if !sessions.contains(where: { $0.id == selection }) { selection = sessions.first?.id }
                recovery = try files.reconcile(library.sources())
                message = "Completed"
            } catch { message = "Could not complete this operation. Check the file, available space and permissions." }
            working = false
            refresh()
        }
    }
    func export(_ format: ExportFormat) {
        guard let id = selection, let url = destination("SoundLens.\(format.rawValue)") else { return }
        run { [library] in try library.export(session: id, format: format).write(to: url, options: .atomic) }
    }
    func backup() {
        guard let url = destination("SoundLens.zip") else { return }
        run { [library] in try library.backup(to: url) }
    }
    func restore() {
        guard !ai.active, !ai.busy, let url = choose([.zip]), ask("Replace the local library?", "Back up first. This replaces local sessions and removes unmatched audio. The backup contains text only.") else { return }
        player?.pause()
        run { [library] in try library.restore(from: url) }
    }
    func forget(_ thoughts: Bool) {
        guard !ai.active, !ai.busy, let id = selection, ask(thoughts ? "Delete the entire session?" : "Remove content and keep thoughts?",
            "This cannot be undone. External copies and provider data are separate.") else { return }
        player?.pause()
        run { [library] in try library.forget(session: id, includingThoughts: thoughts) }
    }
}
