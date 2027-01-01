import SwiftUI
import Storage
import Intelligence

struct AssistantPane: View {
    @Bindable var ai: Assistant
    let model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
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
