import SwiftUI
import Storage
import Intelligence

struct AssistantPane: View {
    @Bindable var ai: Assistant
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var showRange = false
    private var session: String? { model.selectedEntry?.session ?? model.selection }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Intelligence").font(.title2.bold())
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !ai.active {
                Picker("Provider", selection: $ai.draft.mode) {
                    Text("Local loopback").tag(Provider.Mode.local)
                    Text("Remote HTTPS").tag(Provider.Mode.remote)
                }.pickerStyle(.segmented)
                .onChange(of: ai.draft.mode) {
                    key = ""
                    ai.draft = ai.draft.mode == .remote ? .deepSeek :
                        Provider(mode: .local, endpoint: "http://127.0.0.1:11434/v1/chat/completions", model: "")
                }
                TextField("Full chat completions URL", text: $ai.draft.endpoint)
                    .onChange(of: ai.draft.endpoint) { key = "" }
                TextField("Model identifier", text: $ai.draft.model)
                SecureField("API key • blank uses Keychain if present", text: $key)
                Text("Remote services require a key. Loopback can run without one. Only use a trusted endpoint. Model calls may incur charges.")
                HStack {
                    Button("Enable for this launch") {
                        ai.configure(key: key.isEmpty ? nil : key)
                        key = ""
                    }.buttonStyle(.borderedProminent)
                    Button("Remove stored key…") {
                        if model.ask("Remove the key for this endpoint?", ai.draft.endpoint) {
                            ai.disable(forget: true)
                            key = ""
                        }
                    }
                }.disabled(ai.busy)
            } else {
                Text(ai.draft.model).font(.headline)
                Text(ai.draft.endpoint).font(.caption.monospaced()).textSelection(.enabled)
                HStack {
                    Button("Test with synthetic text") { ai.test() }.disabled(ai.busy)
                    Button("Disable and cancel", role: .destructive) { ai.disable() }
                }
                Divider()
                Text("Text leaves SoundLens only for the actions you authorize. A provider may keep a copy. No audio is sent.")
                if let session {
                    Text("Session " + session).font(.caption.monospaced())
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Allow sending personal thoughts separately", isOn: $ai.thoughts)
                        if let row = model.selectedEntry, ["external","mic","thought"].contains(row.kind) {
                            Button("Analyze selected text…") {
                                if model.ask("Send this source to \(ai.draft.model)?", "Send the selected original for punctuation review and cited knowledge extraction.") {
                                    ai.analyze(session, id: row.id)
                                }
                            }.disabled(row.kind == "thought" && !ai.thoughts)
                        }
                        Button("Analyze a segment or time range…") { showRange = true }
                            .sheet(isPresented: $showRange) {
                                RangeSheet(ai: ai, model: model, session: session)
                            }
                        if ai.automatic == nil {
                            Button("Analyze session and follow new text…") {
                                let scope = ai.thoughts ? "including personal thoughts" : "excluding personal thoughts"
                                if model.ask("Allow ongoing analysis of this session?", "Send existing and future final text, \(scope), one request per source. Charges may accumulate. Disable to revoke.") {
                                    ai.follow(session)
                                }
                            }
                        }
                        Divider()
                        TextField("Question or keywords • one session", text: $ai.question)
                        Button("Find a supporting quote…") {
                            if model.ask("Send question and up to six matches?", "Only matching original text from the selected session will be sent. Questions may contain personal information.") {
                                ai.ask(session)
                            }
                        }.disabled(ai.question.isEmpty)
                    }.disabled(ai.busy || ai.automatic != nil || ai.pressure || model.working)
                    if let answer = ai.result {
                        ScrollView { Text(answer.quote).textSelection(.enabled) }.frame(maxHeight: 100)
                        Button("Open citation") {
                            model.pendingEntry = answer.id
                            model.query = ""
                            model.selection = session
                            model.refresh()
                            dismiss()
                        }
                    }
                }
            }
            Divider()
            if ai.pressure { Text("Optional analysis paused under resource pressure.") }
            Text(ai.status).foregroundStyle(.secondary)
        }.padding(24).frame(width: 520)
    }
}

/// Parse decimal seconds without rounding an authorization outward.
enum SessionSeconds {
    static func nanos(_ value: String) -> Int64? {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(components.count), value.count <= 20,
              components.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } })
        else { return nil }
        let fraction = components.count == 2 ? String(components[1]) : ""
        guard fraction.count <= 9 else { return nil }
        return Int64(String(components[0]) + fraction + String(repeating: "0", count: 9 - fraction.count))
    }

    static func string(_ time: Int64) -> String {
        let whole = time / 1_000_000_000
        var fraction = String(format: "%09lld", time % 1_000_000_000)
        while fraction.last == "0" { fraction.removeLast() }
        return fraction.isEmpty ? String(whole) : "\(whole).\(fraction)"
    }
}

private struct RangeSheet: View {
    let ai: Assistant
    let model: Model
    let session: String
    @Environment(\.dismiss) private var dismiss
    @State private var segments: [AnalysisSegment] = []
    @State private var chosen = ""
    @State private var from = ""
    @State private var to = ""
    @State private var message = ""

    private var selected: AnalysisSegment? { segments.first { $0.id == chosen } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Analyze a range").font(.title2.bold())
            Text("Only complete Apple transcripts within both limits are eligible. Thoughts and partial text stay private.")
            Picker("Segment", selection: $chosen) {
                ForEach(segments) { segment in
                    Text("\(segment.title) · \(clockText(segment.start))").tag(segment.id)
                }
            }.onChange(of: chosen) {
                if let selected {
                    from = SessionSeconds.string(selected.start)
                    to = selected.end.map(SessionSeconds.string) ?? ""
                    message = ""
                }
            }
            Text("Seconds from the start of this session").font(.caption)
            HStack {
                TextField("From", text: $from)
                Text("to")
                TextField("End in seconds", text: $to)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Review request…") { review() }
                    .disabled(selected == nil || !ai.active || ai.busy || ai.pressure || model.working)
            }
        }.padding(22).frame(width: 420)
        .onAppear {
            do {
                segments = try model.library.analysisSegments(session: session)
                chosen = model.selectedEntry?.segment ?? segments.first?.id ?? ""
                if segments.isEmpty { message = "No segments are available." }
            } catch { message = "Cannot load the local segment list." }
        }
    }

    private func review() {
        guard let selected, let start = SessionSeconds.nanos(from), let end = SessionSeconds.nanos(to),
              start >= selected.start, end <= (selected.end ?? Int64.max), start < end
        else { message = "Enter increasing decimal seconds inside this segment."; return }
        do {
            let request = try ai.review(session, segment: chosen, start: start, end: end)
            guard !request.window.ids.isEmpty else { message = "No complete transcripts in this range."; return }
            let count = request.window.ids.count
            let info = """
            \(request.provider.endpoint)
            \(selected.title) · \(from) to \(to) seconds
            Up to \(count) source requests. Charges may apply. Thoughts are excluded. Completed jobs are skipped.
            """
            guard model.ask("Send these sources to \(request.provider.model)?", info),
                  selected.id == chosen, start == SessionSeconds.nanos(from), end == SessionSeconds.nanos(to),
                  !model.working else { return }
            ai.confirm(request, currentSession: model.selectedEntry?.session ?? model.selection)
            dismiss()
        } catch LibraryError.exceedsLimit { message = "More than 32 transcripts. Choose a shorter range." }
        catch { message = "Could not review sources. Recheck authorization." }
    }
}
