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
