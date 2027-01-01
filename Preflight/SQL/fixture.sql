-- Synthetic identifiers and nanosecond intervals for the Python and GRDB probes.
INSERT INTO sessions(id,created_at,state) VALUES('s1',1,'saved'),('s2',2,'saved');
INSERT INTO segments VALUES('g1','s1',0,100,'first'),('g2','s2',0,100,'second');
INSERT INTO source_intervals VALUES('a1','s1',1,'external',0,100),('a2','s2',1,'external',0,100);
INSERT INTO transcript_units VALUES
    ('u1','s1','g1','a1','e1',10,20,'alpha'),
    ('u2','s2','g2','a2','e2',10,20,'beta');
INSERT INTO transcript_revisions VALUES('r1','u1',1,'acoustic','gamma','fixture',NULL);
INSERT INTO personal_thoughts VALUES('t1','s1',110,120,'delta');
INSERT INTO bookmarks VALUES('b1','s1',15,'mark');
INSERT INTO consent_grants VALUES
    ('c1','https://example.invalid','segment','g1',1,10,NULL),
    ('ct','https://example.invalid','thought','t1',1,10,NULL);
INSERT INTO ai_jobs(id,segment_id,idempotency_key,snapshot_json,consent_generation,state)
    VALUES('j1','g1','k1','{"fixture":"privatecanary"}',1,'running');
INSERT INTO ai_job_inputs VALUES
    ('i1','j1','u1','r1',NULL,'c1'),('it','j1',NULL,NULL,'t1','ct');
INSERT INTO ai_cursors VALUES('g1',0);
INSERT INTO search_documents(entity_id,kind,revision,title,body,tokenizer_version)
    VALUES('u1','unit','u1','','alpha','fixture');
