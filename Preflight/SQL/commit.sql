-- Fixture only. Caller owns the transaction and rolls back on every error.
INSERT INTO ai_artifacts VALUES('f1','j1','summary',1,'epsilon','https://example.invalid','fixture','v1');
INSERT INTO knowledge_items VALUES('k1','claim',1);
INSERT INTO knowledge_revisions VALUES('v1','k1',1,'zeta','fixture','v1',NULL);
INSERT INTO source_references VALUES
    ('sr1','v1','u1','r1',NULL),('srt','v1',NULL,NULL,'t1');
INSERT INTO search_documents(entity_id,kind,revision,title,body,tokenizer_version) VALUES
    ('f1','artifact','f1','','epsilon','fixture'),
    ('k1','knowledge','v1','','zeta','fixture');
-- Both comparisons must succeed or the caller rolls back every write.
CREATE TEMP TABLE compare_and_swap(affected INTEGER NOT NULL CHECK(affected=1));
UPDATE ai_cursors SET cursor=20 WHERE segment_id='g1' AND cursor=0;
INSERT INTO compare_and_swap VALUES(changes());
UPDATE ai_jobs SET state='done' WHERE id='j1' AND state='running';
INSERT INTO compare_and_swap VALUES(changes());
DROP TABLE compare_and_swap;
