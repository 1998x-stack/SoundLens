import Core
import SwiftUI
import Storage
import Audio
import AVFoundation

struct Workspace: View {
    @Bindable var model: Model
    @State private var editing: Entry?
    @State private var settings = false
    @State private var intelligence = false
    @State private var filter = "All"
    @State private var follow = true
    @State private var speakerLabels = false
    var idle: Bool { model.live.phase == .idle && !model.working }
    var body: some View {
        NavigationSplitView {
            List(model.sessions, selection: $model.selection) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.created.formatted(date: .abbreviated, time: .shortened)).fontWeight(.medium)
                    HStack {
                        Text(clockText(item.duration)).monospacedDigit()
                        Text(item.state.capitalized)
                        if item.retain { Image(systemName: "waveform") }
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 5)
            }
            .navigationTitle("Sessions")
            .navigationSplitViewColumnWidth(min: 190, ideal: 221)
            .onChange(of: model.selection) {
                model.query = ""
                model.selectedEntry = nil
                model.refresh()
            }
            .safeAreaInset(edge: .bottom) {
                Button("Settings and backups", systemImage: "gearshape") { settings = true }
                    .buttonStyle(.plain).padding()
            }
        } content: {
            VStack(spacing: 0) {
                HStack {
                    Picker("Filter", selection: $filter) {
                        ForEach(["All","Thoughts","Knowledge","Marks"], id: \.self) { Text($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    Toggle("Speaker labels", systemImage: "person.wave.2", isOn: $speakerLabels)
                        .toggleStyle(.button).labelStyle(.iconOnly)
                        .help("Show speaker information separately from the audio source. Speech recognition does not identify people.")
                }.padding()
                Divider()
                timeline
                if !model.message.isEmpty { Text(model.message).font(.callout).padding(8) }
                if model.live.phase != .idle {
                    HStack {
                        Text(model.live.phase.rawValue)
                        Spacer()
                        Toggle("Follow live", isOn: $follow)
                        Button("Recorder") { model.show() }
                    }.padding()
                }
            }
            .searchable(text: $model.query, prompt: "Search all sessions")
            .onChange(of: model.query) { model.refresh() }
            .navigationTitle(model.query.isEmpty ? "Timeline" : "Search results")
            .navigationSplitViewColumnWidth(min: 300, ideal: 408)
        } detail: {
            detail.frame(minWidth: 250)
        }
        .toolbar {
            Button(model.ai.active ? "AI enabled" : "Intelligence", systemImage: model.ai.active ? "sparkles.rectangle.stack.fill" : "sparkles") {
                model.ai.resultReset()
                intelligence = true
            }.disabled(model.working)

            Button("Show recorder", systemImage: "waveform.circle") { model.show() }
            Button("Transcribe file", systemImage: "doc.badge.plus") {
                if let file = model.choose([.audio]) { model.start(file) }
            }.disabled(!idle)
            Button("Play and transcribe lecture", systemImage: "play.square") {
                if model.resources.state != .critical, let file = model.choose([.audio]), model.ask("Play and transcribe this file?", "Play this file aloud and capture SoundLens audio only. Allow SoundLens to pause playback during your thoughts and resume it afterward.") {
                    model.player?.pause()
                    model.show()
                    Task { await model.control.start(.process(getpid()), locale: model.locale, retain: model.retain, playLecture: file) }
                }
            }.disabled(!idle)
            Menu("Export", systemImage: "square.and.arrow.up") {
                ForEach(ExportFormat.allCases, id: \.rawValue) { format in
                    Button(format.rawValue.uppercased()) { model.export(format) }
                }
            }.disabled(model.selection == nil || !idle || !model.query.isEmpty)
            Menu("Delete", systemImage: "trash") {
                Button("Delete recording, keep thoughts") { model.forget(false) }
                Button("Delete including thoughts", role: .destructive) { model.forget(true) }
            }.disabled(model.selection == nil || !idle || !model.query.isEmpty || model.ai.active || model.ai.busy).help("Disable AI before deleting a session")
        }
        .sheet(item: $editing) { entry in
            NoteEditor(model: model, entry: entry)
        }
        .sheet(isPresented: $intelligence) {
            AssistantPane(ai: model.ai, model: model)
        }
        .sheet(isPresented: $settings) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Settings").font(.title2.bold())
                    Spacer()
                    Button("Done") { settings = false }.keyboardShortcut(.defaultAction)
                }
                ScrollView { VStack(alignment: .leading, spacing: 14) { SettingsPane(model: model).disabled(!idle) } }.frame(height: 420)
            }.padding(24).frame(width: 520)
        }
    }

    var entries: [Entry] {
        NoteAccess.latest(model.rows).filter { entry in
            switch filter {
            case "Thoughts": return entry.kind == "thought"
            case "Knowledge": return entry.kind == "knowledge"
            case "Marks": return ["bookmark","segment"].contains(entry.kind)
            default: return true
            }
        }
    }

    private func sourceLabel(_ entry: Entry) -> String {
        switch entry.kind {
        case "external": "External audio"
        case "mic": "Microphone"
        case "thought" where entry.source != nil: "Microphone thought"
        default: entry.kind.capitalized
        }
    }

    var timeline: some View {
        ScrollViewReader { reader in
            List(entries, selection: $model.selectedEntry) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(clockText(item.start)).monospacedDigit()
                        Text(sourceLabel(item)).fontWeight(.semibold)
                        if item.model != nil { Image(systemName: "sparkles") }
                    }.font(.caption).foregroundStyle(.secondary)
                    if speakerLabels && ["external","mic","thought"].contains(item.kind) {
                        Text("Speaker unknown").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(item.text).lineLimit(5)
                }.padding(.vertical, 6).tag(item)
            }
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView(model.query.isEmpty ? "No entries" : "No matches",
                        systemImage: model.query.isEmpty ? "waveform" : "magnifyingglass",
                        description: Text(model.query.isEmpty ? "Record speech or transcribe an audio file." : "Try another word or filter."))
                }
            }
            .onChange(of: model.selectedEntry?.id) {
                if let id = model.selectedEntry?.id { reader.scrollTo(id) }
            }
            .onChange(of: model.rows.last?.id) {
                if follow && model.query.isEmpty && model.selection == model.live.session, let last = entries.last {
                    reader.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder var detail: some View {
        if let entry = model.selectedEntry {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(entry.kind.capitalized).font(.title.bold())
                    Text("\(clockText(entry.start)) – \(clockText(entry.end))").monospacedDigit()
                    Text(entry.text).font(.title3).textSelection(.enabled)
                    Divider()
                    if ["external","mic","revision","knowledge","thought"].contains(entry.kind) {
                        Button(entry.kind == "knowledge" ? "Revise note" : "Save linked note", systemImage: "square.and.pencil") {
                            filter = "All"
                            editing = entry
                        }.disabled(!idle)
                    }
                    if entry.kind == "knowledge" && entry.model == nil { Text("Local note · Revision \(entry.version)") }
                    if entry.kind == "knowledge" && entry.version > 1 && model.query.isEmpty {
                        DisclosureGroup("Earlier versions") {
                            ForEach(model.rows.filter { $0.id == entry.id && $0.version < entry.version }, id: \.revision) { old in
                                Text("v\(old.version) · " + old.text).textSelection(.enabled)
                            }
                        }
                    }
                    if let engine = entry.model { Text("\(engine) · Revision \(entry.version)") }
                    Text("Session").font(.headline)
                    Text(entry.session).font(.caption.monospaced()).textSelection(.enabled)
                    Text("Source reference").font(.headline)
                    Text(entry.parent ?? entry.id).font(.caption.monospaced()).textSelection(.enabled)
                    if let source = entry.source,
                       model.sessions.contains(where: { $0.id == entry.session && $0.retain }) {
                        HStack {
                            Button("Play source") { model.play(source) }
                            Button("Stop") { model.player?.pause() }
                            Button("Export audio") { model.exportAudio(source) }
                        }.disabled(!idle)
                    }
                    if !model.query.isEmpty || entry.parent != nil {
                        Button("Open in timeline") {
                            let id = entry.parent ?? entry.id
                            model.selection = entry.session
                            model.query = ""
                            filter = "All"
                            model.refresh()
                            model.pendingEntry = id
                        }
                    }
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("Source details", systemImage: "text.quote",
                description: Text("Select a transcript, thought or bookmark to inspect its source and time."))
        }
    }
}

struct SettingsPane: View {
    @Bindable var model: Model
    var body: some View {
        HStack {
            Language(model: model)
            Button("Install Apple speech assets") {
                model.run { [language = model.locale] in try await AudioEpoch.installAssets(locale: language) }
            }
        }
        Toggle("Keep audio for new recordings on this launch", isOn: $model.retain)
        Text("By default SoundLens keeps text only. Failed temporary chunks may remain for up to 24 hours of recovery, with cleanup on launch. No auxiliary model is installed.")
            .foregroundStyle(.secondary)
        Divider()
        HStack {
            Button("Back up text library") { model.backup() }
            Button("Restore…") { model.restore() }.disabled(model.ai.active || model.ai.busy).help("Disable AI before restoring")
            Button("Rebuild index") { model.run { [library = model.library] in try library.rebuildIndex() } }
        }
        Text("Exports and backups are unencrypted local copies. Disable AI before deleting or restoring sessions.").font(.caption)
        if !model.recovery.isEmpty {
            Text("Interrupted audio • \(model.recovery.count) sources")
            ForEach(model.recovery.prefix(5)) { source in
                HStack {
                    Text(String(source.session.prefix(8)) + " • " + clockText(source.start))
                    Button("Check and recover…") { model.recoverSource(source) }
                    Button("Discard…", role: .destructive) {
                        if model.ask("Discard temporary audio?", "Text already saved will remain available.") {
                            model.run { [files = model.files] in try files.discard(source) }
                        }
                    }
                }
            }
        }
        Divider()
        HStack {
            Text("Resources · " + model.resources.state.rawValue.capitalized)
            Spacer()
            Button("Export local diagnostics…") {
                guard let url = model.destination("SoundLens-diagnostics.json") else { return }
                do { try model.resources.diagnostics().write(to: url, options: .atomic) }
                catch { model.message = "Could not export diagnostics." }
            }
        }
        DisclosureGroup("Global shortcuts") {
            Toggle("Enable shortcuts", isOn: $model.shortcutsOn)
                .onChange(of: model.shortcutsOn) { model.installKeys() }
            Toggle("Also require Shift", isOn: $model.shifted)
            Grid(alignment: .leading) {
                ForEach(HotKeys.names.indices, id: \.self) { index in
                    GridRow {
                        Text(HotKeys.names[index])
                        Text(model.shifted ? "⌃⌥⇧" : "⌃⌥")
                        Picker(HotKeys.names[index], selection: $model.bindings[index]) {
                            ForEach(HotKeys.keys, id: \.self) { Text($0) }
                        }.labelsHidden().frame(width: 94)
                    }
                }
            }
            Button("Apply shortcuts") { model.installKeys() }.disabled(!model.shortcutsOn)
        }
        Text(model.message).font(.caption)
    }
}

extension Model {
    func recoverSource(_ source: SourceInfo) {
        guard ask("Recover sealed chunks as new sessions?", "The interrupted session will stay unchanged. Each verified chunk is transcribed separately. Existing text may overlap. Unsealed audio is not imported.") else { return }
        run { [files, library, locale] in
            let chunks = try files.chunks(source.id)
            guard !chunks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            for chunk in chunks {
                let controller = SessionController(library: library, folder: files.url)
                await controller.start(.file(chunk), locale: locale, retain: false, realtime: false)
                for await state in controller.updates where state.phase == .idle {
                    guard state.notice.isEmpty else { throw CocoaError(.fileReadUnknown) }
                    break
                }
            }
        }
    }

    func play(_ source: String) {
        do {
            let urls = try files.chunks(source)
            guard !urls.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            player = AVQueuePlayer(items: urls.map { AVPlayerItem(url: $0) })
            player?.play()
        } catch { message = "Archived audio is missing or failed verification." }
    }

    func exportAudio(_ source: String) {
        let destination = NSOpenPanel()
        destination.canChooseDirectories = true
        destination.canChooseFiles = false
        guard destination.runModal() == .OK, let folder = destination.url else { return }
        run { [files] in
            let urls = try files.chunks(source)
            guard !urls.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            let output = folder.appendingPathComponent("SoundLens-" + source)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            for url in urls {
                try FileManager.default.copyItem(at: url, to: output.appendingPathComponent(url.lastPathComponent))
            }
        }
    }
}
