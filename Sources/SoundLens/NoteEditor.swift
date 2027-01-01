import SwiftUI
import Storage

struct NoteEditor: View {
    let model: Model
    let entry: Entry
    @State private var text: String
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    init(model: Model, entry: Entry) {
        self.model = model
        self.entry = entry
        _text = State(initialValue: entry.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(entry.kind == "knowledge" ? "Revise note" : "New linked note").font(.title2.bold())
            Text("Source · \(clockText(entry.start))  \(entry.kind.capitalized)").foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body).padding(6)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator))
                .accessibilityLabel("Note text")
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            HStack {
                Text("Stored locally with a source link.").font(.caption)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        let id = try NoteAccess.save(entry, text: text, in: model.library)
                        model.selection = entry.session
                        model.query = ""
                        model.pendingEntry = id
                        model.refresh()
                        dismiss()
                    } catch {
                        self.error = "Could not save. Check the source, available space or conflicting revisions."
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.utf8.count > 24_000 || model.working)
            }
        }.padding(20).frame(width: 490, height: 330)
    }
}

enum NoteAccess {
    static func latest(_ rows: [Entry]) -> [Entry] {
        let versions = rows.reduce(into: [String:Int]()) { result, entry in
            if entry.kind == "knowledge" {
                result[entry.id] = max(result[entry.id, default: 0], entry.version)
            }
        }
        return rows.filter { $0.kind != "knowledge" || $0.version == versions[$0.id] }
    }

    static func save(_ entry: Entry, text: String, in library: Library) throws -> String {
        if entry.kind == "knowledge" {
            try library.reviseKnowledge(session: entry.session, id: entry.id, expectedRevision: entry.revision, text: text)
            return entry.id
        }
        if entry.kind == "revision" {
            let timeline = try library.timeline(session: entry.session)
            var source = entry
            var seen = Set<String>()
            while source.kind == "revision" {
                guard seen.insert(source.id).inserted, let parent = source.parent,
                      let next = timeline.first(where: { $0.id == parent }) else { throw LibraryError.invalidEvent }
                source = next
            }
            return try library.saveKnowledge(session: entry.session, sourceID: source.id, revisionID: entry.id, text: text)
        }
        return try library.saveKnowledge(session: entry.session, sourceID: entry.id, text: text)
    }
}
