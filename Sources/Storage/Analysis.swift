import CryptoKit
import Foundation
import GRDB

/// A short-lived claim on one committed source. Text stays in memory. Only the
/// request identity, model, source IDs and consent snapshot go into the queue.
public struct AnalysisJob: Sendable {
    public let id, sourceID, session, provider, model, text: String
    public let thought: Bool
    fileprivate let segment, parent: String?
    fileprivate let key, snapshot: String
}

private let promptVersion = "soundlens-source-v1"

private func namespace(_ session: String, _ provider: String, _ model: String) throws -> String {
    guard !session.isEmpty, !model.isEmpty, model.utf8.count <= 128, provider.utf8.count <= 1024,
          let url = URLComponents(string: provider), url.host != nil, url.user == nil, url.password == nil,
          url.query == nil, url.fragment == nil,
          url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1","[::1]"].contains(url.host))
    else { throw LibraryError.invalidEvent }
    let data = try JSONEncoder().encode([session,provider,model,promptVersion])
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + ":"
}

extension Library {
    /// Only complete Apple units and sealed personal thoughts are dispatchable.
    /// Per-source receipts handle out-of-order completion without skipping holes.
    public func pendingAnalysis(session: String, provider: String, model: String, thoughts: Bool,
                                limit: Int = 8) throws -> [String] {
        let prefix = try namespace(session, provider, model)
        return try pool.read { db in
            try String.fetchAll(db, sql: """
                WITH candidates(id,start_ns) AS (
                    SELECT id,start_ns FROM transcript_units WHERE session_id=? AND original!=''
                    UNION ALL SELECT id,start_ns FROM personal_thoughts WHERE session_id=? AND ? AND text!=''
                )
                SELECT c.id FROM candidates c WHERE NOT EXISTS (
                    SELECT 1 FROM ai_jobs j WHERE j.idempotency_key=?||c.id AND
                    (j.state='done' OR j.attempts>=3 OR (j.state='running' AND j.lease_until>?))
                ) ORDER BY c.start_ns,c.id LIMIT ?
                """, arguments: [session,session,thoughts,prefix,Int64(Date().timeIntervalSince1970),min(max(0,limit),32)])
        }
    }

    /// Every call is made under an explicit provider authorization by the
    /// application. Reclaiming an expired lease rotates the job ID, so late
    /// replies cannot be confused with a new attempt for the same source.
    public func beginAnalysis(session: String, id: String, provider: String, model: String,
                              thoughts: Bool, manual: Bool = false) throws -> AnalysisJob? {
        let prefix = try namespace(session, provider, model)
        let jobID = UUID().uuidString
        let key = manual ? "manual:" + jobID : prefix + id
        return try pool.write { db in
            let now = Int64(Date().timeIntervalSince1970)
            let inputs = try Row.fetchAll(db, sql: """
                SELECT original AS body,segment_id,
                    (SELECT id FROM transcript_revisions WHERE unit_id=u.id ORDER BY version DESC LIMIT 1) parent
                FROM transcript_units u WHERE session_id=? AND id=?
                UNION ALL SELECT text,NULL,NULL FROM personal_thoughts WHERE session_id=? AND id=?
                """, arguments: [session,id,session,id])
            guard inputs.count == 1, let row = inputs.first else { throw LibraryError.invalidEvent }
            let segment: String? = row["segment_id"]
            let parent: String? = row["parent"]
            let text: String = row["body"]
            let thought = segment == nil
            guard !text.isEmpty, thoughts || !thought else { throw LibraryError.invalidEvent }
            guard text.utf8.count <= 24_000 else { throw LibraryError.exceedsLimit }
            var attempts = 0
            if let existing = try Row.fetchOne(db, sql: "SELECT * FROM ai_jobs WHERE idempotency_key=?", arguments: [key]) {
                let state: String = existing["state"]
                let until: Int64? = existing["lease_until"]
                attempts = existing["attempts"]
                guard state != "done", attempts < 3, state != "running" || (until ?? 0) <= now else { return nil }
                try db.execute(sql: "DELETE FROM ai_jobs WHERE idempotency_key=?", arguments: [key])
            }
            let kind = thought ? "thought" : "segment"
            let scope = segment ?? id
            let grant = try Row.fetchOne(db, sql: """
                SELECT id,generation,revoked_at FROM consent_grants
                WHERE provider_origin=? AND scope_kind=? AND scope_id=? ORDER BY generation DESC LIMIT 1
                """, arguments: [provider,kind,scope])
            let generation: Int64
            let grantID: String
            if let grant, grant.hasNull(atIndex: 2) {
                generation = grant["generation"]
                grantID = grant["id"]
            } else {
                let previous: Int64 = grant?["generation"] ?? 0
                guard previous < Int64.max else { throw LibraryError.invalidState }
                generation = previous + 1
                grantID = UUID().uuidString
                try db.execute(sql: "INSERT INTO consent_grants VALUES(?,?,?,?,?,?,NULL)",
                               arguments: [grantID,provider,kind,scope,generation,now])
            }
            let snapshot = String(decoding: try JSONEncoder().encode([model,promptVersion]), as: UTF8.self)
            try db.execute(sql: "INSERT INTO ai_jobs VALUES(?,?,?,?,?,'running',?,?)",
                           arguments: [jobID,segment,key,snapshot,generation,attempts + 1,now + 120])
            try db.execute(sql: "INSERT INTO ai_job_inputs VALUES(?,?,?,?,?,?)",
                           arguments: [UUID().uuidString,jobID,thought ? nil : id,parent,thought ? id : nil,grantID])
            return AnalysisJob(id: jobID, sourceID: id, session: session, provider: provider, model: model,
                               text: text, thought: thought, segment: segment, parent: parent, key: key, snapshot: snapshot)
        }
    }

    private static func checkAnalysis(_ db: Database, _ job: AnalysisJob) throws {
        let source = try String.fetchOne(db, sql: """
            SELECT coalesce(u.original,t.text) FROM ai_jobs j
            JOIN ai_job_inputs i ON j.id=i.job_id JOIN consent_grants c ON c.id=i.grant_id
            LEFT JOIN transcript_units u ON u.id=i.unit_id LEFT JOIN personal_thoughts t ON t.id=i.thought_id
            WHERE j.id=? AND j.state='running' AND j.idempotency_key=? AND j.snapshot_json=?
            AND j.lease_until>? AND c.provider_origin=? AND i.revision_id IS ?
            AND i.unit_id IS ? AND i.thought_id IS ? AND coalesce(u.session_id,t.session_id)=?
            AND NOT EXISTS(SELECT 1 FROM invalid_inputs WHERE job_id=j.id)
            """, arguments: [job.id,job.key,job.snapshot,Int64(Date().timeIntervalSince1970),job.provider,
                              job.parent,job.thought ? nil : job.sourceID,job.thought ? job.sourceID : nil,job.session])
        guard let source, source.utf8.elementsEqual(job.text.utf8) else { throw LibraryError.invalidState }
    }

    public func validateAnalysis(_ job: AnalysisJob) throws {
        try pool.read { try Self.checkAnalysis($0, job) }
    }

    public func cancelAnalysis(_ job: AnalysisJob) throws {
        try pool.write { db in
            try db.execute(sql: "UPDATE ai_jobs SET state='cancelled',lease_until=NULL WHERE id=? AND state='running'",
                           arguments: [job.id])
        }
    }

    /// Call at startup and whenever authorization changes. Restarts must never
    /// resume sending queued text under stale consent.
    public func revokeAnalysis() throws {
        try pool.write { db in
            try db.execute(sql: """
                UPDATE consent_grants SET revoked_at=max(granted_at,?) WHERE revoked_at IS NULL
                """, arguments: [Int64(Date().timeIntervalSince1970)])
        }
    }

    public func commitAnalysis(_ job: AnalysisJob, refined: String?, items: [String]) throws {
        try pool.write { db in
            try Self.save(db, job: job, refined: refined, items: items, setID: nil)
        }
    }

    /// A confirmed range may contain several independently authorized requests.
    /// Publish their receipts and projections together. Preserve one receipt per
    /// source for deletion and per-unit retries. No transcript data in the set ID.
    public func commitAnalysisSet(_ results: [(job: AnalysisJob, refined: String?, items: [String])]) throws {
        guard (2...32).contains(results.count), let first = results.first?.job, first.segment != nil,
              Set(results.map { $0.job.sourceID }).count == results.count,
              results.allSatisfy({ $0.job.session == first.session && $0.job.segment == first.segment &&
                  $0.job.provider == first.provider && $0.job.model == first.model && !$0.job.thought })
        else { throw LibraryError.invalidEvent }
        let ids = try JSONEncoder().encode(results.map { $0.job.id }.sorted())
        let setID = SHA256.hash(data: ids).map { String(format: "%02x", $0) }.joined()
        try pool.write { db in
            for result in results {
                try Self.save(db, job: result.job, refined: result.refined, items: result.items, setID: setID)
            }
        }
    }

    private static func save(_ db: Database, job: AnalysisJob, refined: String?,
                             items: [String], setID: String?) throws {
        let values = items + [refined].compactMap { $0 }
        guard items.count <= 12, Set(items).count == items.count, !job.thought || refined == nil,
              values.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  && !$0.utf8.contains(0) && $0.utf8.count <= 24_000 }),
              values.reduce(0, { $0 + $1.utf8.count }) <= 32_768 else { throw LibraryError.invalidEvent }
        let encoded = try JSONEncoder().encode([[refined],items.map { Optional($0) }])
        let payload = String(decoding: encoded, as: UTF8.self)
        // Keep existing single-result bodies byte-compatible.
        let body = setID.map { #"{"setID":"\#($0)","result":\#(payload)}"# } ?? payload
        if let prior = try String.fetchOne(db, sql: """
            SELECT a.body FROM ai_artifacts a JOIN ai_jobs j ON j.id=a.job_id
            WHERE j.id=? AND j.state='done' AND a.provider=? AND a.model=? AND a.kind='analysis'
            """, arguments: [job.id,job.provider,job.model]) {
            guard prior.utf8.elementsEqual(body.utf8) else { throw LibraryError.invalidEvent }
            return
        }
        try Self.checkAnalysis(db, job)
        let now = Int64(Date().timeIntervalSince1970)
        try db.execute(sql: "INSERT INTO ai_artifacts VALUES(?,?,'analysis',1,?,?,?,?)",
                       arguments: [UUID().uuidString,job.id,body,job.provider,job.model,promptVersion])
        // The job trigger checks the input is still the latest revision.
        // Run it before adding the next derivative in this same transaction.
        try db.execute(sql: "UPDATE ai_jobs SET state='done',lease_until=NULL WHERE id=? AND state='running'",
                       arguments: [job.id])
        try Self.requireChanged(db)
        if let refined {
            let revision = UUID().uuidString
            try db.execute(sql: """
                INSERT INTO transcript_revisions SELECT ?,?,coalesce(max(version),0)+1,'ai',?,?,?
                FROM transcript_revisions WHERE unit_id=?
                """, arguments: [revision,job.sourceID,refined,job.model,job.parent,job.sourceID])
            try Self.index(db, id: revision, kind: "revision", text: refined)
        }
        for text in items {
            let item = UUID().uuidString
            let version = UUID().uuidString
            try db.execute(sql: "INSERT INTO knowledge_items VALUES(?,'claim',?)", arguments: [item,now])
            try db.execute(sql: "INSERT INTO knowledge_revisions VALUES(?,?,1,?,?,?,'unverified')",
                           arguments: [version,item,text,job.model,promptVersion])
            // Always cite the immutable input actually sent, never the AI output.
            try db.execute(sql: "INSERT INTO source_references VALUES(?,?,?,NULL,?)",
                           arguments: [UUID().uuidString,version,job.thought ? nil : job.sourceID,
                                       job.thought ? job.sourceID : nil])
            try Self.index(db, id: item, kind: "knowledge", text: text, revision: version)
        }
        // Segment progress counts unique processed finals. Manual re-analysis,
        // changing providers, and retries never move the cursor twice.
        if let segment = job.segment, try Int.fetchOne(db, sql: """
            SELECT count(*) FROM ai_job_inputs i JOIN ai_jobs j ON j.id=i.job_id
            WHERE i.unit_id=? AND j.state='done'
            """, arguments: [job.sourceID]) == 1 {
            if let cursor = try Int64.fetchOne(db, sql: "SELECT cursor FROM ai_cursors WHERE segment_id=?",
                                               arguments: [segment]) {
                try db.execute(sql: "UPDATE ai_cursors SET cursor=cursor+1 WHERE segment_id=? AND cursor=?",
                               arguments: [segment,cursor])
            } else {
                try db.execute(sql: "INSERT INTO ai_cursors VALUES(?,1)", arguments: [segment])
            }
            try Self.requireChanged(db)
        }
    }
}
