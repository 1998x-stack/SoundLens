import Foundation
import GRDB

public enum ExportFormat: String, CaseIterable, Sendable {
    case md, txt, json, srt, vtt
}

extension Library {
    private struct Citation: FetchableRecord, Codable {
        let knowledgeRevision: String
        let source: String
        let revision: String?
    }

    private struct Export: Encodable {
        let schemaVersion = 1
        let session: String
        let timeline: [Entry]
        let citations: [Citation]
        let thoughtFinals: [Entry]
    }

    public func export(session: String, format: ExportFormat) throws -> Data {
        let record = try pool.read { db in
            let entries = try Entry.fetchAll(db, sql: """
                SELECT * FROM timeline WHERE session=?
                ORDER BY start, CASE kind WHEN 'segment' THEN 0 ELSE 1 END,version,id
                """, arguments: [session])
            let citations = try Citation.fetchAll(db, sql: """
                SELECT s.knowledge_revision_id knowledgeRevision, coalesce(s.unit_id,s.thought_id) source,
                       s.revision_id revision FROM source_references s
                JOIN timeline t ON t.revision=s.knowledge_revision_id AND t.kind='knowledge'
                WHERE t.session=? ORDER BY knowledgeRevision,s.id
                """, arguments: [session])
            let finals = try Entry.fetchAll(db, sql: """
                SELECT f.id,a.session_id session,'thought' kind,f.original text,f.start_ns start,f.end_ns end,
                       f.source_id source,NULL segment,NULL model,f.source_id parent,1 version,f.id revision
                FROM thought_finals f JOIN source_intervals a ON a.id=f.source_id
                WHERE a.session_id=? AND a.end_ns IS NOT NULL ORDER BY start,f.id
                """, arguments: [session])
            return Export(session: session, timeline: entries, citations: citations, thoughtFinals: finals)
        }
        switch format {
        case .json:
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys,.prettyPrinted]
            return try encoder.encode(record)
        case .md, .txt:
            let markdown = format == .md
            var document = markdown ? "# SoundLens\n\n" : "SoundLens\n"
            // Indented code blocks prevent interpreted links or HTML in untrusted text.
            let indent = markdown ? "    " : ""
            document += "\(indent)Session \(session)\n\n"
            for entry in record.timeline {
                let start = Self.clock(entry.start / 1_000_000)
                let end = Self.clock(entry.end / 1_000_000)
                let header = "\(start) – \(end)  \(entry.kind)  \(entry.id)  v\(entry.version)"
                let model = entry.model.map { "  model=\($0)" } ?? ""
                let parent = entry.parent.map { "  source=\($0)" } ?? ""
                let block = header + model + parent + "\n" + entry.text
                document += block.components(separatedBy: .newlines).map { indent + $0 }.joined(separator: "\n") + "\n\n"
            }
            return Data(document.utf8)
        case .srt, .vtt:
            let vtt = format == .vtt
            var document = vtt ? "WEBVTT\n\n" : ""
            let aggregates = Set(record.thoughtFinals.compactMap(\.source))
            let lines = record.timeline.filter {
                $0.kind == "external" || $0.kind == "mic" || ($0.kind == "thought" && !aggregates.contains($0.id))
            }
            var n = 0
            for entry in (lines + record.thoughtFinals).sorted(by: { ($0.start,$0.id) < ($1.start,$1.id) }) {
                let plain = entry.text.split(whereSeparator: \.isNewline).joined(separator: " ")
                guard !plain.isEmpty else { continue }
                let start = entry.start / 1_000_000
                let end = max(start + 1, entry.end / 1_000_000)
                n += 1
                document += (vtt ? entry.id : String(n)) + "\n"
                document += Self.clock(start, comma: !vtt) + " --> " + Self.clock(end, comma: !vtt) + "\n"
                if entry.kind == "thought" { document += "[Thought] " }
                document += plain.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") + "\n\n"
            }
            return Data(document.utf8)
        }
    }

    static func clock(_ ms: Int64, comma: Bool = false) -> String {
        String(format: "%02lld:%02lld:%02lld", ms / 3_600_000, ms / 60_000 % 60, ms / 1_000 % 60)
            + (comma ? "," : ".") + String(format: "%03lld", ms % 1_000)
    }
}
