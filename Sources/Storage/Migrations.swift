import GRDB

// Versions 1–3 are the validated SQL in spec 06 and Preflight/SQL/003_guards.sql.
// Freeze them into the binary. MigrationTests verifies byte equality.
enum Schema {
    static var migrations: [(String, String)] {
        [("base", base), ("supplement", supplement), ("guards", guards), ("recording", recording)]
    }

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        for (id, sql) in migrations {
            m.registerMigration(id, foreignKeyChecks: .immediate) { db in try db.execute(sql: sql) }
        }
        return m
    }

    private static let base = """
PRAGMA foreign_keys=ON;
CREATE TABLE sessions(id TEXT PRIMARY KEY, created_at INTEGER NOT NULL, state TEXT NOT NULL CHECK(state IN ('recording','paused','finalizing','saved','incomplete')), retention INTEGER NOT NULL DEFAULT 0 CHECK(retention IN(0,1)));
CREATE TABLE segments(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, start_ns INTEGER NOT NULL CHECK(start_ns>=0), end_ns INTEGER CHECK(end_ns>=start_ns), title TEXT NOT NULL DEFAULT '', UNIQUE(id,session_id));
CREATE UNIQUE INDEX one_open_segment ON segments(session_id) WHERE end_ns IS NULL;
CREATE TABLE source_intervals(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, epoch INTEGER NOT NULL, kind TEXT NOT NULL CHECK(kind IN('external','mic')), start_ns INTEGER NOT NULL CHECK(start_ns>=0), end_ns INTEGER CHECK(end_ns>=start_ns), UNIQUE(session_id,epoch), UNIQUE(id,session_id));
CREATE UNIQUE INDEX one_open_source ON source_intervals(session_id) WHERE end_ns IS NULL;
CREATE TABLE audio_chunks(id TEXT PRIMARY KEY, source_id TEXT NOT NULL REFERENCES source_intervals ON DELETE CASCADE, seq INTEGER NOT NULL CHECK(seq>=0), start_ns INTEGER NOT NULL, end_ns INTEGER NOT NULL CHECK(end_ns>=start_ns), sample_rate INTEGER NOT NULL CHECK(sample_rate>0), channels INTEGER NOT NULL CHECK(channels>0), frames INTEGER NOT NULL CHECK(frames>=0), path TEXT, sha256 TEXT, bytes INTEGER CHECK(bytes>=0), state TEXT NOT NULL CHECK(state IN('staged','ready','archived','deleted','failed')), UNIQUE(source_id,seq));
CREATE TABLE capture_gaps(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, start_ns INTEGER NOT NULL, end_ns INTEGER CHECK(end_ns>=start_ns), reason TEXT NOT NULL);
CREATE TABLE transcript_units(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, segment_id TEXT NOT NULL, source_id TEXT NOT NULL, event_id TEXT NOT NULL, start_ns INTEGER NOT NULL, end_ns INTEGER NOT NULL CHECK(end_ns>=start_ns), original TEXT NOT NULL, FOREIGN KEY(segment_id,session_id) REFERENCES segments(id,session_id) ON DELETE CASCADE, FOREIGN KEY(source_id,session_id) REFERENCES source_intervals(id,session_id) ON DELETE CASCADE, UNIQUE(source_id,event_id));
CREATE TRIGGER immutable_original BEFORE UPDATE OF original ON transcript_units BEGIN SELECT RAISE(ABORT,'immutable original'); END;
CREATE TABLE transcript_revisions(id TEXT PRIMARY KEY, unit_id TEXT NOT NULL REFERENCES transcript_units ON DELETE CASCADE, version INTEGER NOT NULL CHECK(version>0), kind TEXT NOT NULL CHECK(kind IN('acoustic','ai','user')), text TEXT NOT NULL, model TEXT, parent_id TEXT REFERENCES transcript_revisions ON DELETE CASCADE, UNIQUE(unit_id,version));
CREATE TABLE speaker_annotations(id TEXT PRIMARY KEY, unit_id TEXT NOT NULL REFERENCES transcript_units ON DELETE CASCADE, cluster TEXT, confidence REAL CHECK(confidence BETWEEN 0 AND 1));
CREATE TABLE personal_thoughts(id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, start_ns INTEGER NOT NULL, end_ns INTEGER NOT NULL CHECK(end_ns>=start_ns), text TEXT NOT NULL);
CREATE TABLE knowledge_items(id TEXT PRIMARY KEY, kind TEXT NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE knowledge_revisions(id TEXT PRIMARY KEY, item_id TEXT NOT NULL REFERENCES knowledge_items ON DELETE CASCADE, version INTEGER NOT NULL CHECK(version>0), text TEXT NOT NULL, model TEXT, prompt_version TEXT, uncertainty TEXT, UNIQUE(item_id,version));
CREATE TABLE source_references(id TEXT PRIMARY KEY, knowledge_revision_id TEXT NOT NULL REFERENCES knowledge_revisions ON DELETE CASCADE, unit_id TEXT REFERENCES transcript_units ON DELETE CASCADE, revision_id TEXT REFERENCES transcript_revisions ON DELETE CASCADE, thought_id TEXT REFERENCES personal_thoughts ON DELETE CASCADE, CHECK((unit_id IS NOT NULL)+(thought_id IS NOT NULL)=1), CHECK(revision_id IS NULL OR unit_id IS NOT NULL));
CREATE TABLE ai_jobs(id TEXT PRIMARY KEY, segment_id TEXT REFERENCES segments ON DELETE CASCADE, idempotency_key TEXT NOT NULL UNIQUE, snapshot_json TEXT NOT NULL, consent_generation INTEGER NOT NULL, state TEXT NOT NULL CHECK(state IN('pending','running','done','failed','cancelled')), attempts INTEGER NOT NULL DEFAULT 0, lease_until INTEGER);
CREATE TABLE ai_cursors(segment_id TEXT PRIMARY KEY REFERENCES segments ON DELETE CASCADE, cursor INTEGER NOT NULL CHECK(cursor>=0));
CREATE TABLE search_documents(rowid INTEGER PRIMARY KEY, entity_id TEXT NOT NULL, kind TEXT NOT NULL, revision TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, tokenizer_version TEXT NOT NULL, UNIQUE(entity_id,kind));
CREATE VIRTUAL TABLE search_fts USING fts5(title,body,content='search_documents',content_rowid='rowid');
CREATE TRIGGER search_ai AFTER INSERT ON search_documents BEGIN INSERT INTO search_fts(rowid,title,body) VALUES(new.rowid,new.title,new.body); END;
CREATE TRIGGER search_ad AFTER DELETE ON search_documents BEGIN INSERT INTO search_fts(search_fts,rowid,title,body) VALUES('delete',old.rowid,old.title,old.body); END;
CREATE TRIGGER search_au AFTER UPDATE ON search_documents BEGIN INSERT INTO search_fts(search_fts,rowid,title,body) VALUES('delete',old.rowid,old.title,old.body); INSERT INTO search_fts(rowid,title,body) VALUES(new.rowid,new.title,new.body); END;
CREATE TABLE deletion_records(entity_id TEXT PRIMARY KEY, generation INTEGER NOT NULL, deleted_at INTEGER NOT NULL);
CREATE INDEX units_segment_time ON transcript_units(segment_id,start_ns);
CREATE INDEX refs_unit ON source_references(unit_id);
CREATE INDEX refs_thought ON source_references(thought_id);
CREATE INDEX jobs_state ON ai_jobs(state,lease_until);
"""

    private static let supplement = """
CREATE TABLE bookmarks(id TEXT PRIMARY KEY NOT NULL, session_id TEXT NOT NULL REFERENCES sessions ON DELETE CASCADE, time_ns INTEGER NOT NULL CHECK(time_ns>=0), label TEXT NOT NULL DEFAULT '');
CREATE TABLE consent_grants(id TEXT PRIMARY KEY NOT NULL, provider_origin TEXT NOT NULL, scope_kind TEXT NOT NULL CHECK(scope_kind IN ('segment','session','library','thought')), scope_id TEXT NOT NULL, generation INTEGER NOT NULL CHECK(generation>=0), granted_at INTEGER NOT NULL, revoked_at INTEGER CHECK(revoked_at>=granted_at), UNIQUE(provider_origin,scope_kind,scope_id,generation));
CREATE TABLE ai_job_inputs(id TEXT PRIMARY KEY NOT NULL, job_id TEXT NOT NULL REFERENCES ai_jobs ON DELETE CASCADE, unit_id TEXT REFERENCES transcript_units ON DELETE CASCADE, revision_id TEXT REFERENCES transcript_revisions ON DELETE CASCADE, thought_id TEXT REFERENCES personal_thoughts ON DELETE CASCADE, grant_id TEXT NOT NULL REFERENCES consent_grants, CHECK((unit_id IS NOT NULL)+(thought_id IS NOT NULL)=1), CHECK(revision_id IS NULL OR unit_id IS NOT NULL));
CREATE TABLE ai_artifacts(id TEXT PRIMARY KEY NOT NULL, job_id TEXT NOT NULL REFERENCES ai_jobs ON DELETE CASCADE, kind TEXT NOT NULL, version INTEGER NOT NULL CHECK(version>0), body TEXT NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL, prompt_version TEXT NOT NULL, UNIQUE(job_id,kind,version));
CREATE TRIGGER job_input_revision_guard BEFORE INSERT ON ai_job_inputs WHEN NEW.revision_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM transcript_revisions WHERE id=NEW.revision_id AND unit_id=NEW.unit_id) BEGIN SELECT RAISE(ABORT,'revision mismatch'); END;
CREATE TRIGGER source_ref_revision_guard BEFORE INSERT ON source_references WHEN NEW.revision_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM transcript_revisions WHERE id=NEW.revision_id AND unit_id=NEW.unit_id) BEGIN SELECT RAISE(ABORT,'revision mismatch'); END;
"""

    private static let guards = """
-- Forward-only preflight migration. Never publish a partially migrated database.
-- Timeline intervals are half open. A segment boundary can fall inside a source.
CREATE INDEX segments_time ON segments(session_id,start_ns);
CREATE INDEX sources_time ON source_intervals(session_id,start_ns);
CREATE INDEX chunks_time ON audio_chunks(source_id,start_ns);
CREATE INDEX units_source_time ON transcript_units(source_id,start_ns);
CREATE INDEX inputs_unit ON ai_job_inputs(unit_id);
CREATE INDEX inputs_thought ON ai_job_inputs(thought_id);
CREATE INDEX inputs_grant ON ai_job_inputs(grant_id);
CREATE UNIQUE INDEX single_live_source ON source_intervals((1)) WHERE end_ns IS NULL;

-- A legacy TEXT PRIMARY KEY accepts NULL. Check before insert so that
-- INSERT OR REPLACE cannot implicitly cascade away source records.
CREATE TRIGGER session_insert BEFORE INSERT ON sessions
WHEN NEW.id IS NULL OR EXISTS (SELECT 1 FROM sessions WHERE id=NEW.id)
BEGIN SELECT RAISE(ABORT,'invalid session'); END;
CREATE TRIGGER session_fixed BEFORE UPDATE OF id ON sessions
BEGIN SELECT RAISE(ABORT,'immutable session id'); END;
CREATE TRIGGER gap_insert BEFORE INSERT ON capture_gaps
WHEN NEW.id IS NULL OR NEW.start_ns<0
BEGIN SELECT RAISE(ABORT,'invalid gap'); END;
CREATE TRIGGER gap_fixed BEFORE UPDATE OF id,session_id,start_ns ON capture_gaps
BEGIN SELECT RAISE(ABORT,'immutable gap identity'); END;
CREATE TRIGGER speaker_insert BEFORE INSERT ON speaker_annotations WHEN NEW.id IS NULL
BEGIN SELECT RAISE(ABORT,'invalid speaker id'); END;
CREATE TRIGGER speaker_fixed BEFORE UPDATE OF id ON speaker_annotations
BEGIN SELECT RAISE(ABORT,'immutable annotation id'); END;
CREATE TRIGGER thought_insert BEFORE INSERT ON personal_thoughts WHEN
    NEW.id IS NULL OR NEW.start_ns<0 OR EXISTS (SELECT 1 FROM personal_thoughts WHERE id=NEW.id)
    OR EXISTS (SELECT 1 FROM deletion_records WHERE entity_id=NEW.id)
BEGIN SELECT RAISE(ABORT,'invalid thought'); END;
CREATE TRIGGER knowledge_insert BEFORE INSERT ON knowledge_items
WHEN NEW.id IS NULL OR EXISTS (SELECT 1 FROM knowledge_items WHERE id=NEW.id)
BEGIN SELECT RAISE(ABORT,'invalid knowledge id'); END;
CREATE TRIGGER knowledge_fixed BEFORE UPDATE OF id ON knowledge_items
BEGIN SELECT RAISE(ABORT,'immutable knowledge id'); END;
CREATE TRIGGER version_insert BEFORE INSERT ON knowledge_revisions
WHEN NEW.id IS NULL OR EXISTS (SELECT 1 FROM knowledge_revisions
    WHERE id=NEW.id OR (item_id=NEW.item_id AND version=NEW.version))
BEGIN SELECT RAISE(ABORT,'invalid knowledge revision'); END;
CREATE TRIGGER version_fixed BEFORE UPDATE ON knowledge_revisions
BEGIN SELECT RAISE(ABORT,'immutable knowledge revision'); END;
CREATE TRIGGER reference_insert BEFORE INSERT ON source_references
WHEN NEW.id IS NULL OR EXISTS (SELECT 1 FROM source_references WHERE id=NEW.id)
BEGIN SELECT RAISE(ABORT,'invalid source reference'); END;
CREATE TRIGGER input_insert BEFORE INSERT ON ai_job_inputs
WHEN EXISTS (SELECT 1 FROM ai_job_inputs WHERE id=NEW.id)
BEGIN SELECT RAISE(ABORT,'duplicate input'); END;
CREATE TRIGGER job_insert BEFORE INSERT ON ai_jobs
WHEN NEW.id IS NULL OR NEW.state='done' OR EXISTS (
    SELECT 1 FROM ai_jobs WHERE id=NEW.id OR idempotency_key=NEW.idempotency_key)
BEGIN SELECT RAISE(ABORT,'invalid job or duplicate key'); END;
CREATE TRIGGER cursor_insert BEFORE INSERT ON ai_cursors
WHEN NEW.segment_id IS NULL OR EXISTS (SELECT 1 FROM ai_cursors WHERE segment_id=NEW.segment_id)
BEGIN SELECT RAISE(ABORT,'invalid cursor'); END;
CREATE TRIGGER ledger_insert BEFORE INSERT ON deletion_records WHEN NEW.entity_id IS NULL
BEGIN SELECT RAISE(ABORT,'invalid deletion id'); END;
CREATE TRIGGER ledger_fixed BEFORE UPDATE OF entity_id ON deletion_records
BEGIN SELECT RAISE(ABORT,'immutable deletion id'); END;

CREATE TRIGGER segment_insert BEFORE INSERT ON segments BEGIN
    SELECT RAISE(ABORT,'invalid segment id') WHERE NEW.id IS NULL OR
        EXISTS (SELECT 1 FROM segments WHERE id=NEW.id);
    SELECT RAISE(ABORT,'segment overlap') WHERE EXISTS (
        SELECT 1 FROM segments WHERE session_id=NEW.session_id
        AND (NEW.end_ns IS NULL OR start_ns<NEW.end_ns)
        AND (end_ns IS NULL OR NEW.start_ns<end_ns));
END;
CREATE TRIGGER source_insert BEFORE INSERT ON source_intervals BEGIN
    SELECT RAISE(ABORT,'invalid source or duplicate epoch') WHERE NEW.id IS NULL OR
        EXISTS (SELECT 1 FROM source_intervals WHERE id=NEW.id
            OR (session_id=NEW.session_id AND epoch=NEW.epoch)
            OR (end_ns IS NULL AND NEW.end_ns IS NULL));
    SELECT RAISE(ABORT,'source overlap') WHERE EXISTS (
        SELECT 1 FROM source_intervals WHERE session_id=NEW.session_id
        AND (NEW.end_ns IS NULL OR start_ns<NEW.end_ns)
        AND (end_ns IS NULL OR NEW.start_ns<end_ns));
END;
CREATE TRIGGER segment_close BEFORE UPDATE OF id,session_id,start_ns,end_ns ON segments BEGIN
    SELECT RAISE(ABORT,'invalid segment close') WHERE
        OLD.end_ns IS NOT NULL OR NEW.end_ns IS NULL OR NEW.id IS NOT OLD.id OR
        NEW.session_id<>OLD.session_id OR NEW.start_ns<>OLD.start_ns OR
        EXISTS (SELECT 1 FROM transcript_units WHERE segment_id=OLD.id AND end_ns>NEW.end_ns);
END;
CREATE TRIGGER source_close BEFORE UPDATE ON source_intervals BEGIN
    SELECT RAISE(ABORT,'invalid source close') WHERE
        OLD.end_ns IS NOT NULL OR NEW.end_ns IS NULL OR NEW.id IS NOT OLD.id OR
        NEW.session_id<>OLD.session_id OR NEW.start_ns<>OLD.start_ns OR
        NEW.epoch<>OLD.epoch OR NEW.kind<>OLD.kind OR
        EXISTS (SELECT 1 FROM transcript_units WHERE source_id=OLD.id AND end_ns>NEW.end_ns) OR
        EXISTS (SELECT 1 FROM audio_chunks WHERE source_id=OLD.id AND end_ns>NEW.end_ns);
END;
CREATE TRIGGER chunk_insert BEFORE INSERT ON audio_chunks BEGIN
    SELECT RAISE(ABORT,'invalid chunk id or sequence') WHERE NEW.id IS NULL OR
        EXISTS (SELECT 1 FROM audio_chunks WHERE id=NEW.id OR (source_id=NEW.source_id AND seq=NEW.seq));
    SELECT RAISE(ABORT,'chunk outside source') WHERE NOT EXISTS (
        SELECT 1 FROM source_intervals WHERE id=NEW.source_id AND NEW.start_ns>=start_ns
        AND (end_ns IS NULL OR NEW.end_ns<=end_ns));
    SELECT RAISE(ABORT,'chunk overlap') WHERE EXISTS (
        SELECT 1 FROM audio_chunks WHERE source_id=NEW.source_id
        AND start_ns<NEW.end_ns AND NEW.start_ns<end_ns);
END;
CREATE TRIGGER chunk_timing BEFORE UPDATE OF id,source_id,seq,start_ns,end_ns ON audio_chunks
BEGIN SELECT RAISE(ABORT,'immutable chunk timing'); END;
CREATE TRIGGER unit_insert BEFORE INSERT ON transcript_units BEGIN
    SELECT RAISE(ABORT,'unit outside source or segment') WHERE NOT EXISTS (
        SELECT 1 FROM segments g JOIN source_intervals a ON g.session_id=a.session_id
        WHERE g.id=NEW.segment_id AND a.id=NEW.source_id AND g.session_id=NEW.session_id
        AND NEW.start_ns>=g.start_ns AND NEW.start_ns>=a.start_ns
        AND (g.end_ns IS NULL OR NEW.end_ns<=g.end_ns)
        AND (a.end_ns IS NULL OR NEW.end_ns<=a.end_ns));
    SELECT RAISE(ABORT,'duplicate final or deleted unit') WHERE NEW.id IS NULL OR
        EXISTS (SELECT 1 FROM transcript_units WHERE id=NEW.id OR
            (source_id=NEW.source_id AND event_id=NEW.event_id)) OR
        EXISTS (SELECT 1 FROM deletion_records WHERE entity_id=NEW.id);
END;
CREATE TRIGGER unit_metadata BEFORE UPDATE ON transcript_units
BEGIN SELECT RAISE(ABORT,'immutable final'); END;
CREATE TRIGGER revision_insert BEFORE INSERT ON transcript_revisions BEGIN
    SELECT RAISE(ABORT,'invalid revision parent') WHERE NEW.parent_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM transcript_revisions WHERE id=NEW.parent_id
            AND unit_id=NEW.unit_id AND version<NEW.version);
    SELECT RAISE(ABORT,'duplicate revision') WHERE NEW.id IS NULL OR EXISTS (
        SELECT 1 FROM transcript_revisions WHERE id=NEW.id OR
            (unit_id=NEW.unit_id AND version=NEW.version));
END;
CREATE TRIGGER revision_fixed BEFORE UPDATE ON transcript_revisions
BEGIN SELECT RAISE(ABORT,'immutable revision'); END;
CREATE TRIGGER reference_fixed BEFORE UPDATE ON source_references
BEGIN SELECT RAISE(ABORT,'immutable reference'); END;
CREATE TRIGGER input_fixed BEFORE UPDATE ON ai_job_inputs
BEGIN SELECT RAISE(ABORT,'immutable input'); END;
CREATE TRIGGER thought_fixed BEFORE UPDATE ON personal_thoughts
BEGIN SELECT RAISE(ABORT,'immutable thought'); END;
CREATE TRIGGER preserve_thought BEFORE DELETE ON sessions
WHEN EXISTS (SELECT 1 FROM personal_thoughts WHERE session_id=OLD.id)
BEGIN SELECT RAISE(ABORT,'independent thoughts require session shell'); END;

-- Grant checks use the job's consent snapshot, the selected provider and the
-- exact input type. A library grant must never include personal thoughts.
CREATE UNIQUE INDEX active_grant ON consent_grants(provider_origin,scope_kind,scope_id)
    WHERE revoked_at IS NULL;
CREATE TRIGGER grant_insert BEFORE INSERT ON consent_grants BEGIN
    SELECT RAISE(ABORT,'stale grant') WHERE EXISTS (SELECT 1 FROM consent_grants WHERE id=NEW.id) OR EXISTS (
        SELECT 1 FROM consent_grants WHERE provider_origin=NEW.provider_origin
        AND scope_kind=NEW.scope_kind AND scope_id=NEW.scope_id AND (generation>=NEW.generation OR revoked_at IS NULL));
END;
CREATE TRIGGER grant_fixed BEFORE UPDATE ON consent_grants WHEN
    OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL OR NEW.id<>OLD.id OR
    NEW.granted_at<>OLD.granted_at OR NEW.provider_origin<>OLD.provider_origin OR
    NEW.generation<>OLD.generation OR NEW.scope_kind<>OLD.scope_kind OR NEW.scope_id<>OLD.scope_id
BEGIN SELECT RAISE(ABORT,'only grant revocation allowed'); END;
CREATE TRIGGER revoke_pending AFTER UPDATE OF revoked_at ON consent_grants BEGIN
    UPDATE ai_jobs SET state='cancelled',lease_until=NULL
        WHERE state IN ('pending','running') AND id IN
        (SELECT job_id FROM ai_job_inputs WHERE grant_id=OLD.id);
END;
CREATE VIEW invalid_inputs AS
    SELECT i.job_id, i.id FROM ai_job_inputs i
    JOIN ai_jobs j ON j.id=i.job_id JOIN consent_grants c ON c.id=i.grant_id
    LEFT JOIN personal_thoughts t ON t.id=i.thought_id
    LEFT JOIN segments g ON g.id=j.segment_id
    LEFT JOIN transcript_units u ON u.id=i.unit_id
    LEFT JOIN source_intervals a ON a.id=u.source_id
    WHERE c.revoked_at IS NOT NULL OR c.generation<>j.consent_generation
        OR (j.segment_id IS NOT NULL AND (u.segment_id<>j.segment_id OR t.session_id<>g.session_id))
        OR (i.thought_id IS NOT NULL AND (c.scope_kind<>'thought' OR c.scope_id<>i.thought_id))
        OR (i.unit_id IS NOT NULL AND (a.kind='mic' OR NOT (
            (c.scope_kind='segment' AND c.scope_id=u.segment_id)
            OR (c.scope_kind='session' AND c.scope_id=u.session_id)
            OR (c.scope_kind='library' AND c.scope_id='*'))))
        OR i.revision_id IS NOT (SELECT id FROM transcript_revisions WHERE unit_id=i.unit_id
            ORDER BY version DESC LIMIT 1)
        OR EXISTS (SELECT 1 FROM deletion_records WHERE entity_id IN
            (i.unit_id,i.thought_id,i.revision_id,u.segment_id,u.session_id));
CREATE TRIGGER authorize_input AFTER INSERT ON ai_job_inputs BEGIN
    SELECT RAISE(ABORT,'unauthorized input') WHERE EXISTS
        (SELECT 1 FROM invalid_inputs WHERE id=NEW.id) OR NOT EXISTS
        (SELECT 1 FROM ai_jobs WHERE id=NEW.job_id AND state IN ('pending','running'));
END;
CREATE TRIGGER artifact_fixed BEFORE UPDATE ON ai_artifacts
BEGIN SELECT RAISE(ABORT,'immutable artifact'); END;
CREATE TRIGGER artifact_insert BEFORE INSERT ON ai_artifacts BEGIN
    SELECT RAISE(ABORT,'duplicate artifact') WHERE EXISTS (
        SELECT 1 FROM ai_artifacts WHERE id=NEW.id OR
            (job_id=NEW.job_id AND kind=NEW.kind AND version=NEW.version));
    SELECT RAISE(ABORT,'invalid job or provider') WHERE NOT EXISTS
        (SELECT 1 FROM ai_jobs WHERE id=NEW.job_id AND state='running') OR EXISTS
        (SELECT 1 FROM ai_job_inputs i JOIN consent_grants c ON i.grant_id=c.id
            WHERE i.job_id=NEW.job_id AND c.provider_origin<>NEW.provider) OR EXISTS
        (SELECT 1 FROM invalid_inputs WHERE job_id=NEW.job_id) OR NOT EXISTS
        (SELECT 1 FROM ai_job_inputs WHERE job_id=NEW.job_id);
END;
CREATE TRIGGER job_commit BEFORE UPDATE OF state ON ai_jobs WHEN NEW.state='done' BEGIN
    SELECT RAISE(ABORT,'stale or missing result') WHERE OLD.state<>'running' OR
        EXISTS (SELECT 1 FROM invalid_inputs WHERE job_id=OLD.id) OR
        NOT EXISTS (SELECT 1 FROM ai_artifacts WHERE job_id=OLD.id);
END;
CREATE TRIGGER job_identity BEFORE UPDATE OF id,segment_id,idempotency_key,consent_generation ON ai_jobs
BEGIN SELECT RAISE(ABORT,'immutable request'); END;
CREATE TRIGGER job_terminal BEFORE UPDATE OF state,attempts,lease_until ON ai_jobs
WHEN OLD.state IN ('done','cancelled')
BEGIN SELECT RAISE(ABORT,'terminal job'); END;
CREATE TRIGGER cursor_monotonic BEFORE UPDATE ON ai_cursors
WHEN NEW.cursor<=OLD.cursor OR NEW.segment_id IS NOT OLD.segment_id
BEGIN SELECT RAISE(ABORT,'cursor must advance'); END;

-- Deleting any cited input invalidates the complete derivative, even if its
-- other inputs still exist. Removing the parent first keeps cascades finite.
CREATE TRIGGER input_removed AFTER DELETE ON ai_job_inputs BEGIN
    DELETE FROM ai_jobs WHERE id=OLD.job_id;
END;
CREATE TRIGGER reference_removed AFTER DELETE ON source_references BEGIN
    DELETE FROM knowledge_revisions WHERE id=OLD.knowledge_revision_id;
END;
CREATE TRIGGER knowledge_removed AFTER DELETE ON knowledge_revisions BEGIN
    DELETE FROM search_documents WHERE kind='knowledge' AND revision=OLD.id;
    DELETE FROM knowledge_items WHERE id=OLD.item_id AND NOT EXISTS
        (SELECT 1 FROM knowledge_revisions WHERE item_id=OLD.item_id);
END;
CREATE TRIGGER artifact_removed AFTER DELETE ON ai_artifacts BEGIN
    DELETE FROM search_documents WHERE kind='artifact' AND entity_id=OLD.id;
END;
CREATE TRIGGER unit_removed AFTER DELETE ON transcript_units BEGIN
    DELETE FROM search_documents WHERE kind='unit' AND entity_id=OLD.id;
END;
CREATE TRIGGER revision_removed AFTER DELETE ON transcript_revisions BEGIN
    DELETE FROM search_documents WHERE kind='revision' AND entity_id=OLD.id;
END;
CREATE TRIGGER thought_removed AFTER DELETE ON personal_thoughts BEGIN
    DELETE FROM search_documents WHERE kind='thought' AND entity_id=OLD.id;
END;
CREATE TRIGGER segment_removed AFTER DELETE ON segments BEGIN
    DELETE FROM search_documents WHERE kind='segment' AND entity_id=OLD.id;
END;
CREATE TRIGGER segment_renamed AFTER UPDATE OF title ON segments BEGIN
    DELETE FROM search_documents WHERE kind='segment' AND entity_id=OLD.id;
END;
CREATE VIEW searchable_versions(entity_id,kind,revision) AS
    SELECT id,'unit',id FROM transcript_units UNION ALL
    SELECT id,'revision',id FROM transcript_revisions UNION ALL
    SELECT id,'segment',id FROM segments UNION ALL
    SELECT id,'thought',id FROM personal_thoughts UNION ALL
    SELECT item_id,'knowledge',id FROM knowledge_revisions UNION ALL
    SELECT id,'artifact',id FROM ai_artifacts;
CREATE TRIGGER search_insert BEFORE INSERT ON search_documents WHEN NOT EXISTS
    (SELECT 1 FROM searchable_versions WHERE entity_id=NEW.entity_id
        AND kind=NEW.kind AND revision=NEW.revision)
BEGIN SELECT RAISE(ABORT,'orphan projection'); END;
CREATE TRIGGER search_update BEFORE UPDATE ON search_documents WHEN NOT EXISTS
    (SELECT 1 FROM searchable_versions WHERE entity_id=NEW.entity_id
        AND kind=NEW.kind AND revision=NEW.revision)
BEGIN SELECT RAISE(ABORT,'orphan projection'); END;

-- A v2 database may already contain rows that passed the old insert-only
-- guards. Reject the migration atomically instead of silently losing rows.
CREATE TEMP TABLE validate_v2(valid INTEGER NOT NULL CHECK(valid=1));
INSERT INTO validate_v2 SELECT NOT EXISTS (
    SELECT 1 FROM sessions WHERE id IS NULL
    UNION ALL SELECT 1 FROM segments WHERE id IS NULL
    UNION ALL SELECT 1 FROM source_intervals WHERE id IS NULL
    UNION ALL SELECT 1 FROM audio_chunks WHERE id IS NULL
    UNION ALL SELECT 1 FROM capture_gaps WHERE id IS NULL
    UNION ALL SELECT 1 FROM transcript_units WHERE id IS NULL
    UNION ALL SELECT 1 FROM transcript_revisions WHERE id IS NULL
    UNION ALL SELECT 1 FROM speaker_annotations WHERE id IS NULL
    UNION ALL SELECT 1 FROM personal_thoughts WHERE id IS NULL
    UNION ALL SELECT 1 FROM knowledge_items WHERE id IS NULL
    UNION ALL SELECT 1 FROM knowledge_revisions WHERE id IS NULL
    UNION ALL SELECT 1 FROM source_references WHERE id IS NULL
    UNION ALL SELECT 1 FROM ai_jobs WHERE id IS NULL
    UNION ALL SELECT 1 FROM ai_cursors WHERE segment_id IS NULL
    UNION ALL SELECT 1 FROM deletion_records WHERE entity_id IS NULL
    UNION ALL SELECT 1 FROM capture_gaps WHERE start_ns<0
    UNION ALL SELECT 1 FROM personal_thoughts WHERE start_ns<0
    UNION ALL SELECT 1 FROM source_intervals a JOIN source_intervals b
        ON a.session_id=b.session_id AND a.id<b.id
        AND (a.end_ns IS NULL OR b.start_ns<a.end_ns)
        AND (b.end_ns IS NULL OR a.start_ns<b.end_ns)
    UNION ALL SELECT 1 FROM segments a JOIN segments b
        ON a.session_id=b.session_id AND a.id<b.id
        AND (a.end_ns IS NULL OR b.start_ns<a.end_ns)
        AND (b.end_ns IS NULL OR a.start_ns<b.end_ns)
    UNION ALL SELECT 1 FROM transcript_units u
        JOIN source_intervals a ON a.id=u.source_id JOIN segments g ON g.id=u.segment_id
        WHERE u.start_ns<a.start_ns OR u.start_ns<g.start_ns OR
            u.end_ns>a.end_ns OR u.end_ns>g.end_ns OR u.id IS NULL
    UNION ALL SELECT 1 FROM audio_chunks c JOIN source_intervals a ON a.id=c.source_id
        WHERE c.start_ns<a.start_ns OR c.end_ns>a.end_ns
    UNION ALL SELECT 1 FROM audio_chunks a JOIN audio_chunks b
        ON a.source_id=b.source_id AND a.id<b.id
        AND b.start_ns<a.end_ns AND a.start_ns<b.end_ns
    UNION ALL SELECT 1 FROM transcript_revisions r JOIN transcript_revisions p ON p.id=r.parent_id
        WHERE p.unit_id<>r.unit_id OR p.version>=r.version
    UNION ALL SELECT 1 FROM source_references s JOIN transcript_revisions r ON r.id=s.revision_id
        WHERE s.unit_id<>r.unit_id
    UNION ALL SELECT 1 FROM ai_job_inputs i JOIN transcript_revisions r ON r.id=i.revision_id
        WHERE i.unit_id<>r.unit_id
    UNION ALL SELECT 1 FROM invalid_inputs i JOIN ai_jobs j ON j.id=i.job_id
        WHERE j.state IN ('running','pending')
    UNION ALL SELECT 1 FROM search_documents d WHERE NOT EXISTS (
        SELECT 1 FROM searchable_versions v WHERE v.kind=d.kind
            AND v.entity_id=d.entity_id AND v.revision=d.revision)
    UNION ALL SELECT 1 FROM pragma_foreign_key_check
);
DROP TABLE validate_v2;
"""

    // Metadata boundaries never split or truncate Apple's immutable final.
    // The segment containing its onset owns it. Epoch containment remains strict.
    private static let recording = """
CREATE TABLE thought_sources(
    source_id TEXT NOT NULL PRIMARY KEY REFERENCES source_intervals ON DELETE CASCADE
);
CREATE TABLE thought_finals(
    id TEXT NOT NULL PRIMARY KEY,
    source_id TEXT NOT NULL REFERENCES thought_sources ON DELETE CASCADE,
    event_id TEXT NOT NULL,
    start_ns INTEGER NOT NULL, end_ns INTEGER NOT NULL CHECK(end_ns>=start_ns),
    original TEXT NOT NULL,
    UNIQUE(source_id,event_id)
);
CREATE TRIGGER thought_final_fixed BEFORE UPDATE ON thought_finals
BEGIN SELECT RAISE(ABORT,'immutable thought final'); END;
CREATE TRIGGER thought_final_insert BEFORE INSERT ON thought_finals WHEN NOT EXISTS (
    SELECT 1 FROM source_intervals WHERE id=NEW.source_id AND kind='mic'
      AND start_ns<=NEW.start_ns AND end_ns IS NULL
)
BEGIN SELECT RAISE(ABORT,'thought outside mic interval'); END;
CREATE TRIGGER thought_source_close BEFORE UPDATE OF end_ns ON source_intervals WHEN EXISTS (
    SELECT 1 FROM thought_finals WHERE source_id=OLD.id AND end_ns>NEW.end_ns
)
BEGIN SELECT RAISE(ABORT,'thought outside mic interval'); END;
CREATE INDEX thoughts_time ON thought_finals(source_id,start_ns);
CREATE INDEX bookmarks_time ON bookmarks(session_id,time_ns);
CREATE INDEX gap_time ON capture_gaps(session_id,start_ns);
CREATE INDEX thoughts_session ON personal_thoughts(session_id,start_ns);
CREATE INDEX session_time ON sessions(created_at);
DROP TRIGGER unit_insert;
CREATE TRIGGER unit_insert BEFORE INSERT ON transcript_units BEGIN
    SELECT RAISE(ABORT,'unit outside source or segment') WHERE NOT EXISTS (
        SELECT 1 FROM segments g JOIN source_intervals a ON g.session_id=a.session_id
        WHERE g.id=NEW.segment_id AND a.id=NEW.source_id AND g.session_id=NEW.session_id
        AND NOT EXISTS(SELECT 1 FROM thought_sources WHERE source_id=NEW.source_id)
        AND NEW.start_ns>=g.start_ns AND NEW.start_ns>=a.start_ns
        AND (g.end_ns IS NULL OR NEW.start_ns<g.end_ns)
        AND (a.end_ns IS NULL OR NEW.end_ns<=a.end_ns));
    SELECT RAISE(ABORT,'duplicate final or deleted unit') WHERE NEW.id IS NULL OR
        EXISTS (SELECT 1 FROM transcript_units WHERE id=NEW.id OR
            (source_id=NEW.source_id AND event_id=NEW.event_id)) OR
        EXISTS (SELECT 1 FROM deletion_records WHERE entity_id=NEW.id);
END;
DROP TRIGGER segment_close;
CREATE TRIGGER segment_close BEFORE UPDATE OF id,session_id,start_ns,end_ns ON segments BEGIN
    SELECT RAISE(ABORT,'invalid segment close') WHERE
        OLD.end_ns IS NOT NULL OR NEW.end_ns IS NULL OR NEW.id IS NOT OLD.id OR
        NEW.session_id<>OLD.session_id OR NEW.start_ns<>OLD.start_ns OR
        EXISTS (SELECT 1 FROM transcript_units WHERE segment_id=OLD.id AND start_ns>=NEW.end_ns);
END;
DROP VIEW invalid_inputs;
CREATE VIEW invalid_inputs AS
    SELECT i.job_id, i.id FROM ai_job_inputs i
    JOIN ai_jobs j ON j.id=i.job_id JOIN consent_grants c ON c.id=i.grant_id
    LEFT JOIN personal_thoughts t ON t.id=i.thought_id
    LEFT JOIN segments g ON g.id=j.segment_id
    LEFT JOIN transcript_units u ON u.id=i.unit_id
    LEFT JOIN source_intervals a ON a.id=u.source_id
    WHERE c.revoked_at IS NOT NULL OR c.generation<>j.consent_generation
        OR (j.segment_id IS NOT NULL AND (u.segment_id<>j.segment_id OR t.session_id<>g.session_id))
        OR (i.thought_id IS NOT NULL AND (c.scope_kind<>'thought' OR c.scope_id<>i.thought_id))
        OR (i.unit_id IS NOT NULL AND (EXISTS(SELECT 1 FROM thought_sources WHERE source_id=u.source_id) OR NOT (
            (c.scope_kind='segment' AND c.scope_id=u.segment_id)
            OR (c.scope_kind='session' AND c.scope_id=u.session_id)
            OR (c.scope_kind='library' AND c.scope_id='*'))))
        OR i.revision_id IS NOT (SELECT id FROM transcript_revisions WHERE unit_id=i.unit_id
            ORDER BY version DESC LIMIT 1)
        OR EXISTS (SELECT 1 FROM deletion_records WHERE entity_id IN
            (i.unit_id,i.thought_id,i.revision_id,u.segment_id,u.session_id));
DROP VIEW searchable_versions;
CREATE VIEW searchable_versions(entity_id,kind,revision) AS
    SELECT id,'unit',id FROM transcript_units UNION ALL
    SELECT id,'revision',id FROM transcript_revisions UNION ALL
    SELECT id,'segment',id FROM segments UNION ALL
    SELECT id,'thought',id FROM personal_thoughts UNION ALL
    SELECT item_id,'knowledge',id FROM knowledge_revisions UNION ALL
    SELECT id,'artifact',id FROM ai_artifacts
    UNION ALL SELECT id,'bookmark',id FROM bookmarks;
CREATE TRIGGER bookmark_removed AFTER DELETE ON bookmarks BEGIN
    DELETE FROM search_documents WHERE kind='bookmark' AND entity_id=OLD.id;
END;

-- One projection row resolves to canonical text and time, including offline.
CREATE VIEW timeline(id, session, kind, text, start, end, source, segment, model, parent, version, projection, revision) AS
    SELECT g.id,g.session_id,'segment',g.title,g.start_ns,coalesce(g.end_ns,g.start_ns),
           NULL,g.id,NULL,NULL,1,'segment',g.id FROM segments g
    UNION ALL
    SELECT u.id,u.session_id,a.kind,u.original,u.start_ns,u.end_ns,
           u.source_id,u.segment_id,NULL,NULL,1,'unit',u.id
        FROM transcript_units u JOIN source_intervals a ON a.id=u.source_id
    UNION ALL
    SELECT t.id,t.session_id,'thought',t.text,t.start_ns,t.end_ns,
           a.id,NULL,NULL,NULL,1,'thought',t.id
        FROM personal_thoughts t LEFT JOIN source_intervals a ON a.id=t.id AND a.session_id=t.session_id
    UNION ALL
    SELECT f.id,a.session_id,'thought',f.original,f.start_ns,f.end_ns,
           f.source_id,NULL,NULL,NULL,1,NULL,f.id
        FROM thought_finals f JOIN source_intervals a ON a.id=f.source_id WHERE a.end_ns IS NULL
    UNION ALL
    SELECT id,session_id,'bookmark',label,time_ns,time_ns,
           NULL,NULL,NULL,NULL,1,'bookmark',id FROM bookmarks
    UNION ALL
    SELECT id,session_id,'gap',reason,start_ns,coalesce(end_ns,start_ns),
           NULL,NULL,NULL,NULL,1,NULL,id FROM capture_gaps
    UNION ALL
    SELECT r.id,u.session_id,'revision',r.text,u.start_ns,u.end_ns,
           u.source_id,u.segment_id,r.model,coalesce(r.parent_id,u.id),r.version,'revision',r.id
        FROM transcript_revisions r JOIN transcript_units u ON u.id=r.unit_id
    UNION ALL
    SELECT r.item_id,coalesce(u.session_id,t.session_id),'knowledge',r.text,
           coalesce(u.start_ns,t.start_ns),coalesce(u.end_ns,t.end_ns),coalesce(u.source_id,t.id),
           u.segment_id,r.model,coalesce(s.revision_id,s.unit_id,s.thought_id),r.version,'knowledge',r.id
        FROM knowledge_revisions r JOIN source_references s ON s.knowledge_revision_id=r.id
        LEFT JOIN transcript_units u ON u.id=s.unit_id LEFT JOIN personal_thoughts t ON t.id=s.thought_id
        WHERE s.id=(SELECT min(id) FROM source_references WHERE knowledge_revision_id=r.id);
CREATE INDEX refs_revision ON source_references(knowledge_revision_id,id);
"""
}
