import Foundation
import GRDB

public struct AnalysisSegment: FetchableRecord, Decodable, Identifiable, Sendable {
    public let id, title: String
    public let start: Int64
    public let end: Int64?
}

/// The confirmed set cannot grow if new final text arrives during review.
public struct AnalysisWindow: Sendable {
    public let session, segment: String
    public let start, end: Int64
    public let ids: [String]
    fileprivate init(session: String, segment: String, start: Int64, end: Int64, ids: [String]) {
        self.session = session
        self.segment = segment
        self.start = start
        self.end = end
        self.ids = ids
    }
}

extension Library {
    public func analysisSegments(session: String) throws -> [AnalysisSegment] {
        try pool.read { db in
            try AnalysisSegment.fetchAll(db, sql: """
                SELECT id,title,start_ns AS start,end_ns AS end FROM segments
                WHERE session_id=? ORDER BY start_ns,rowid
                """, arguments: [session])
        }
    }

    /// Never approximate a trim by sending a larger transcript. A single Apple
    /// final may straddle a segment boundary even though it belongs to its onset.
    private static let insideWindow = """
        FROM transcript_units u JOIN segments g ON u.segment_id=g.id AND u.session_id=g.session_id
        WHERE u.session_id=? AND u.segment_id=? AND u.start_ns>=? AND u.end_ns<=?
          AND u.end_ns>u.start_ns AND u.start_ns>=g.start_ns AND (g.end_ns IS NULL OR u.end_ns<=g.end_ns)
          AND u.original!='' AND NOT EXISTS(SELECT 1 FROM thought_sources t WHERE t.source_id=u.source_id)
        """

    public func analysisWindow(session: String, segment: String, start: Int64, end: Int64) throws -> AnalysisWindow {
        guard start >= 0 && start < end else { throw LibraryError.invalidEvent }
        return try pool.read { db in
            let ids = try String.fetchAll(db, sql: "SELECT u.id " + Self.insideWindow +
                " ORDER BY u.start_ns, u.id LIMIT 33", arguments: [session,segment,start,end])
            guard ids.count <= 32 else { throw LibraryError.exceedsLimit }
            return AnalysisWindow(session: session, segment: segment, start: start, end: end, ids: ids)
        }
    }

    public func validateWindow(_ window: AnalysisWindow, job: AnalysisJob) throws {
        guard !job.thought, window.session == job.session, window.ids.contains(job.sourceID)
        else { throw LibraryError.invalidEvent }
        try pool.read { db in
            guard try String.fetchOne(db, sql: "SELECT u.id " + Self.insideWindow + " AND u.id=?",
                                      arguments: [window.session,window.segment,window.start,window.end,job.sourceID]) != nil
            else { throw LibraryError.invalidEvent }
        }
    }
}
