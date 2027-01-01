"""Portable P0 storage experiments. Only synthetic files under private temp roots."""

import hashlib
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from contextlib import closing

HERE = Path(__file__).resolve().parent
SPEC = HERE.parents[1] / "docs/specifications/06_DATA_ARCHITECTURE.md"
BASE, SUPPLEMENT = re.findall(r"```sql\n(.*?)```", SPEC.read_text(), re.S)
GUARDS = (HERE / "003_guards.sql").read_text()
FIXTURE = (HERE / "fixture.sql").read_text()
COMMIT = (HERE / "commit.sql").read_text()


def connect(path):
    db = sqlite3.connect(path, timeout=0.25)
    db.execute("PRAGMA foreign_keys=ON")
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=FULL")
    return db


def transaction(db, script):
    # executescript implicitly commits pending work in legacy sqlite3 mode.
    if db.in_transaction:
        raise RuntimeError("nested script would commit partial work")
    with db:
        db.executescript("BEGIN IMMEDIATE;\n" + script)


def migrate(db, target=3):
    version = db.execute("PRAGMA user_version").fetchone()[0]
    if not version <= target <= 3:
        raise ValueError("unsupported migration")
    for number, script in enumerate((BASE, SUPPLEMENT, GUARDS), 1):
        if version < number <= target:
            transaction(db, script + f"\nPRAGMA user_version={number};")


def validate(db):
    if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
        raise ValueError("integrity")
    if db.execute("PRAGMA foreign_key_check").fetchall():
        raise ValueError("foreign keys")
    with db:
        db.execute("INSERT INTO search_fts(search_fts,rank) VALUES('integrity-check',1)")


def matches(db, term):
    return db.execute(
        "SELECT entity_id FROM search_fts JOIN search_documents d "
        "ON d.rowid=search_fts.rowid WHERE search_fts MATCH ? ORDER BY bm25(search_fts),d.entity_id",
        (term,),
    ).fetchall()


def sanitize(db):
    db.execute("PRAGMA secure_delete=ON")
    transaction(db, """
        UPDATE consent_grants SET revoked_at=granted_at WHERE revoked_at IS NULL;
        UPDATE ai_jobs SET snapshot_json='{}';
        DELETE FROM audio_chunks WHERE state<>'archived';
    """)
    db.execute("VACUUM")


def backup(db, root):
    """Probe online backup and sanitation. No external archived audio in this fixture."""
    stage = root / "snapshot.tmp"
    with closing(connect(stage)) as copy:
        db.backup(copy)
        sanitize(copy)
        validate(copy)
        copy.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    digest = hashlib.sha256(stage.read_bytes()).hexdigest()
    snapshot = root / "snapshot.sqlite"
    os.replace(stage, snapshot)
    return snapshot, digest


def forget_unit(db, ledger, key):
    # Independent commit first. An interrupted delete is retried before readers open.
    with ledger:
        ledger.execute("INSERT OR IGNORE INTO tombstones VALUES(?,1,15)", (key,))
    replay(db, ledger)


def replay(db, ledger):
    with db:
        for row in ledger.execute("SELECT * FROM tombstones"):
            db.execute("INSERT OR IGNORE INTO deletion_records VALUES(?,?,?)", row)
            db.execute("DELETE FROM transcript_units WHERE id=?", (row[0],))


def restore(snapshot, digest, staging, ledger):
    data = snapshot.read_bytes()
    if digest != hashlib.sha256(data).hexdigest():
        raise ValueError("checksum")
    with staging.open("xb") as file:
        file.write(data)
    with closing(connect(staging)) as candidate:
        validate(candidate)
        migrate(candidate)
        # A legacy snapshot may have bypassed export-time scrubbing.
        sanitize(candidate)
        replay(candidate, ledger)
        with candidate:
            candidate.execute("INSERT INTO search_fts(search_fts) VALUES('rebuild')")
        validate(candidate)


def reconcile(db, root):
    """At startup, before reader leases. Classify orphans, never unlink unknown files."""
    expected = {}
    for key, name, checksum in db.execute(
        "SELECT id,path,sha256 FROM audio_chunks WHERE state IN ('ready','staged')"
    ):
        if not name or Path(name).name != name or name in (".", "..") or (root / name).is_symlink():
            raise ValueError("unsafe path")
        if name in expected:
            raise ValueError("duplicate path")
        expected[name] = key, checksum
    with db:
        for name, (key, checksum) in expected.items():
            path = root / name
            valid = path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == checksum
            db.execute("UPDATE audio_chunks SET state=? WHERE id=?", ("ready" if valid else "failed", key))
    return sorted(file.name for file in root.iterdir() if file.name not in expected)


class Storage(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.path = self.root / "live.sqlite"
        self.db = connect(self.path)
        self.addCleanup(self.db.close)
        migrate(self.db)
        transaction(self.db, FIXTURE)

    def scalar(self, sql):
        return self.db.execute(sql).fetchone()[0]

    def reject(self, sql):
        with self.subTest(sql=sql), self.assertRaises(sqlite3.IntegrityError):
            transaction(self.db, sql)

    def test_full_migrations_and_legacy_regression(self):
        self.assertEqual(self.scalar("PRAGMA user_version"), 3)
        self.assertEqual(self.scalar("PRAGMA foreign_keys"), 1)
        self.assertEqual(self.scalar("PRAGMA journal_mode"), "wal")
        migrate(self.db)
        validate(self.db)
        with closing(connect(self.root / "legacy.sqlite")) as legacy:
            migrate(legacy, 2)
            transaction(legacy, FIXTURE)
            # Reproduce the initial gap, preserving all rows across a failed upgrade.
            transaction(legacy, "INSERT INTO segments VALUES('bad','s1',90,110,'overlap')")
            with self.assertRaises(sqlite3.IntegrityError):
                migrate(legacy)
            self.assertEqual(legacy.execute("PRAGMA user_version").fetchone(), (2,))
            self.assertEqual(legacy.execute("SELECT count(*) FROM segments").fetchone(), (3,))
            transaction(legacy, "DELETE FROM segments WHERE id='bad'")
            migrate(legacy)
            self.assertEqual(matches(legacy, "alpha"), [("u1",)])
            validate(legacy)

    def test_session_isolation_and_boundaries(self):
        for sql in (
            "INSERT INTO bookmarks VALUES('x','missing',0,'')",
            "INSERT INTO bookmarks VALUES('x','s1',-1,'')",
            "INSERT INTO transcript_units VALUES('x','s1','g2','a1','e',20,30,'x')",
            "INSERT INTO transcript_units VALUES('x','s1','g1','a2','e',20,30,'x')",
            "INSERT INTO transcript_units VALUES('x','s1','g1','a1','e',90,101,'x')",
            "INSERT INTO transcript_units VALUES('x','s1','g1','a1','e',-1,10,'x')",
            "INSERT INTO segments VALUES('x','s1',50,101,'')",
            "INSERT INTO source_intervals VALUES('x','s1',2,'mic',99,NULL)",
        ):
            self.reject(sql)
        transaction(self.db, """
            INSERT INTO segments VALUES('g3','s1',100,NULL,'');
            INSERT INTO source_intervals VALUES('a3','s1',2,'mic',100,NULL);
            INSERT INTO transcript_units VALUES('u3','s1','g3','a3','e',110,120,'x');
        """)
        self.reject("INSERT INTO source_intervals VALUES('a4','s2',2,'mic',100,NULL)")
        self.reject("INSERT INTO segments VALUES('g4','s1',150,NULL,'')")
        self.reject("UPDATE segments SET end_ns=115 WHERE id='g3'")
        self.reject("UPDATE source_intervals SET end_ns=115 WHERE id='a3'")
        transaction(self.db, """
            UPDATE segments SET end_ns=120 WHERE id='g3';
            UPDATE source_intervals SET end_ns=120 WHERE id='a3';
        """)

    def test_final_and_revision_provenance(self):
        for sql in (
            "UPDATE transcript_units SET original='x'",
            "UPDATE transcript_units SET event_id='x'",
            "INSERT OR REPLACE INTO transcript_units VALUES('u1','s1','g1','a1','e1',10,20,'x')",
            "INSERT INTO transcript_revisions VALUES('r2','u2',2,'ai','x',NULL,'r1')",
            "INSERT INTO transcript_revisions VALUES('r2','u1',1,'ai','x',NULL,'r1')",
            "UPDATE transcript_revisions SET unit_id='u2'",
            "UPDATE ai_job_inputs SET revision_id=NULL",
            "INSERT INTO ai_job_inputs VALUES('i2','j1','u2','r1',NULL,'c1')",
        ):
            self.reject(sql)
        transaction(self.db, COMMIT)
        self.reject("UPDATE source_references SET unit_id='u2' WHERE id='sr1'")
        self.reject("INSERT INTO source_references VALUES('x','v1','u2','r1',NULL)")
        self.assertEqual(self.scalar("SELECT original FROM transcript_units WHERE id='u1'"), "alpha")

    def test_primary_keys_and_replace_cascades(self):
        # TEXT PRIMARY KEY permits NULL on ordinary SQLite rowid tables.
        for sql in (
            "INSERT INTO sessions VALUES(NULL,0,'saved',0)",
            "UPDATE sessions SET id=NULL WHERE id='s2'",
            "INSERT INTO segments VALUES(NULL,'s1',100,120,'x')",
            "INSERT INTO source_intervals VALUES(NULL,'s1',2,'mic',100,120)",
            "INSERT INTO transcript_revisions VALUES(NULL,'u1',2,'user','z',NULL,'r1')",
            "INSERT INTO personal_thoughts VALUES(NULL,'s1',100,120,'x')",
            "INSERT INTO ai_cursors VALUES(NULL,0)",
            "INSERT OR REPLACE INTO sessions VALUES('s1',0,'saved',0)",
            "INSERT OR REPLACE INTO segments VALUES('g1','s1',200,220,'x')",
            "INSERT OR REPLACE INTO source_intervals VALUES('a3','s1',1,'mic',200,220)",
            "INSERT OR REPLACE INTO personal_thoughts VALUES('t1','s1',1,2,'x')",
            "INSERT OR REPLACE INTO ai_job_inputs VALUES('it','j1','u1','r1',NULL,'c1')",
        ):
            self.reject(sql)
        self.assertEqual(self.scalar("SELECT text FROM personal_thoughts WHERE id='t1'"), "delta")
        self.assertEqual(matches(self.db, "alpha"), [("u1",)])
        validate(self.db)

    def test_unrelated_revocation_preserves_authorized_mixed_job(self):
        transaction(self.db, """
            INSERT INTO consent_grants VALUES('c2','https://example.invalid','segment','g2',1,10,NULL);
            UPDATE consent_grants SET revoked_at=11 WHERE id='c2';
        """)
        transaction(self.db, COMMIT)
        self.assertEqual(self.scalar("SELECT count(*) FROM ai_job_inputs"), 2)
        self.assertEqual(self.scalar("SELECT state FROM ai_jobs"), "done")
        self.reject("UPDATE ai_artifacts SET body='changed'")
        self.reject("UPDATE knowledge_revisions SET text='changed'")
        self.reject("INSERT OR REPLACE INTO ai_cursors VALUES('g1',0)")
        self.assertEqual(matches(self.db, "epsilon"), [("f1",)])
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 20)

    def test_atomic_job_and_cursor(self):
        self.reject(COMMIT + "INSERT INTO bookmarks VALUES('b1','s1',0,'duplicate');")
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 0)
        self.assertEqual(self.scalar("SELECT count(*) FROM ai_artifacts"), 0)
        self.assertEqual(matches(self.db, "zeta"), [])
        transaction(self.db, COMMIT)
        self.reject(COMMIT)
        self.reject("INSERT INTO ai_jobs VALUES('j2','g1','k1','{}',1,'pending',0,NULL)")
        self.reject("UPDATE ai_cursors SET cursor=1")
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 20)
        self.assertEqual(self.scalar("SELECT state FROM ai_jobs"), "done")
        self.assertEqual(self.scalar("SELECT count(*) FROM source_references"), 2)
        self.assertEqual(matches(self.db, "zeta"), [("k1",)])

    def test_missing_or_advanced_cursor_discards_entire_result(self):
        transaction(self.db, "UPDATE ai_cursors SET cursor=10 WHERE segment_id='g1'")
        self.reject(COMMIT)
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 10)
        transaction(self.db, "DELETE FROM ai_cursors")
        self.reject(COMMIT)
        self.assertEqual(self.scalar("SELECT state FROM ai_jobs"), "running")
        self.assertEqual(self.scalar("SELECT count(*) FROM ai_artifacts"), 0)
        self.assertEqual(self.scalar("SELECT count(*) FROM knowledge_items"), 0)
        self.assertEqual(matches(self.db, "epsilon OR zeta"), [])
        validate(self.db)

    def test_consent_scope_and_revocation(self):
        self.reject("INSERT INTO ai_job_inputs VALUES('i2','j1','u2',NULL,NULL,'c1')")
        self.reject("INSERT INTO ai_job_inputs VALUES('i2','j1',NULL,NULL,'t1','c1')")
        self.reject(COMMIT.replace("https://example.invalid", "https://else.invalid"))
        with closing(connect(self.path)) as writer:
            transaction(writer, "UPDATE consent_grants SET revoked_at=20 WHERE id='ct'")
        self.assertEqual(self.scalar("SELECT state FROM ai_jobs"), "cancelled")
        self.reject("UPDATE consent_grants SET revoked_at=NULL WHERE id='ct'")
        self.reject(COMMIT)
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 0)
        transaction(self.db, """
            INSERT INTO consent_grants VALUES('ct2','https://example.invalid','thought','t1',2,30,NULL);
            INSERT INTO ai_jobs VALUES('j2','g1','key2','{}',1,'pending',0,NULL);
        """)
        self.reject("INSERT INTO ai_job_inputs VALUES('i3','j2',NULL,NULL,'t1','ct2')")

    def test_new_revision_rejects_inflight_result(self):
        transaction(self.db, "INSERT INTO transcript_revisions VALUES('r2','u1',2,'user','new',NULL,'r1')")
        self.reject(COMMIT)
        self.assertEqual(self.scalar("SELECT cursor FROM ai_cursors"), 0)

    def test_mixed_source_forget_and_projection_cleanup(self):
        transaction(self.db, COMMIT)
        transaction(self.db, """
            INSERT INTO search_documents VALUES(8,'r1','revision','r1','','gamma','fixture');
            INSERT INTO search_documents VALUES(9,'t1','thought','t1','','delta','fixture');
            DELETE FROM transcript_units WHERE id='u1';
        """)
        for table in ("knowledge_items", "knowledge_revisions", "source_references", "ai_jobs",
                      "ai_artifacts", "ai_job_inputs", "transcript_revisions"):
            self.assertEqual(self.scalar(f"SELECT count(*) FROM {table}"), 0, table)
        self.assertEqual(matches(self.db, "alpha OR gamma OR epsilon OR zeta"), [])
        self.assertEqual(matches(self.db, "delta"), [("t1",)])
        self.reject("DELETE FROM sessions WHERE id='s1'")
        transaction(self.db, "DELETE FROM personal_thoughts WHERE id='t1'; DELETE FROM sessions WHERE id='s1';")
        self.assertEqual(matches(self.db, "delta"), [])
        validate(self.db)

    def test_thought_deletion_invalidates_mixed_outputs(self):
        transaction(self.db, COMMIT)
        transaction(self.db, "DELETE FROM personal_thoughts")
        self.assertEqual(matches(self.db, "epsilon OR zeta"), [])
        self.assertEqual(matches(self.db, "alpha"), [("u1",)])
        self.assertEqual(self.scalar("SELECT count(*) FROM ai_jobs"), 0)
        validate(self.db)

    def test_fts_update_delete_rebuild_and_rollback(self):
        self.assertEqual(matches(self.db, "alpha"), [("u1",)])
        self.reject("UPDATE search_documents SET entity_id='absent'")
        self.reject("UPDATE search_documents SET body='new'; UPDATE transcript_units SET original='x';")
        self.assertEqual(matches(self.db, "new"), [])
        self.assertEqual(matches(self.db, "alpha"), [("u1",)])
        transaction(self.db, "UPDATE search_documents SET body='new'")
        self.assertEqual(matches(self.db, "alpha"), [])
        transaction(self.db, "INSERT INTO search_fts(search_fts) VALUES('rebuild')")
        self.assertEqual(matches(self.db, "new"), [("u1",)])
        transaction(self.db, "DELETE FROM search_documents")
        self.assertEqual(matches(self.db, "new"), [])
        validate(self.db)

    def test_legacy_snapshot_reauthorization_and_missing_ledger(self):
        snapshot = self.root / "legacy.sqlite"
        with closing(connect(snapshot)) as legacy:
            migrate(legacy, 2)
            transaction(legacy, FIXTURE)
        digest = hashlib.sha256(snapshot.read_bytes()).hexdigest()
        stage = self.root / "restore.sqlite"
        with closing(connect(self.root / "ledger.sqlite")) as ledger:
            with self.assertRaisesRegex(sqlite3.OperationalError, "tombstones"):
                restore(snapshot, digest, self.root / "incomplete.sqlite", ledger)
            ledger.execute("CREATE TABLE tombstones(entity_id TEXT PRIMARY KEY, generation INTEGER, deleted_at INTEGER)")
            restore(snapshot, digest, stage, ledger)
        with closing(connect(stage)) as restored:
            self.assertEqual(restored.execute("PRAGMA user_version").fetchone(), (3,))
            self.assertEqual(restored.execute("SELECT state,snapshot_json FROM ai_jobs").fetchall(),
                             [("cancelled", "{}")])
            self.assertEqual(restored.execute("SELECT id FROM consent_grants WHERE revoked_at IS NULL").fetchall(), [])
            self.assertEqual(matches(restored, "alpha"), [("u1",)])
            validate(restored)

    def test_wal_snapshot_and_ledger_restore(self):
        transaction(self.db, COMMIT)
        with closing(connect(self.path)) as reader, closing(connect(self.root / "ledger.sqlite")) as ledger:
            ledger.execute("CREATE TABLE tombstones(entity_id TEXT PRIMARY KEY, generation INTEGER, deleted_at INTEGER)")
            reader.execute("BEGIN")
            self.assertEqual(matches(reader, "alpha"), [("u1",)])
            transaction(self.db, """
                INSERT INTO audio_chunks VALUES('tmp','a1',0,0,10,16000,1,1,'tempchunkcanary',NULL,1,'staged');
            """)
            with closing(connect(self.path)) as writer:
                writer.execute("BEGIN IMMEDIATE")
                writer.execute("INSERT INTO bookmarks VALUES('b2','s1',30,'pendingcanary')")
                snapshot, digest = backup(self.db, self.root)
                writer.commit()
            self.assertEqual(self.scalar("SELECT count(*) FROM bookmarks"), 2)
            with closing(connect(snapshot)) as saved:
                self.assertEqual(saved.execute("SELECT id FROM bookmarks").fetchall(), [("b1",)])
                self.assertEqual(saved.execute("SELECT count(*) FROM audio_chunks").fetchone(), (0,))
                self.assertEqual(matches(saved, "alpha"), [("u1",)])
            for canary in (b"privatecanary", b"tempchunkcanary", b"pendingcanary"):
                self.assertNotIn(canary, snapshot.read_bytes())
            forget_unit(self.db, ledger, "u1")
            self.assertEqual(matches(self.db, "alpha"), [])
            self.assertEqual(matches(reader, "alpha"), [("u1",)])
            reader.commit()
            self.assertEqual(matches(reader, "alpha"), [])
            stage = self.root / "restore.sqlite"
            with self.assertRaisesRegex(ValueError, "checksum"):
                restore(snapshot, "bad", stage, ledger)
            self.assertFalse(stage.exists())
            restore(snapshot, digest, stage, ledger)
            with closing(connect(stage)) as candidate:
                replay(candidate, ledger)
                self.assertEqual(matches(candidate, "alpha OR epsilon OR zeta"), [])
                self.assertEqual(candidate.execute("SELECT id FROM personal_thoughts").fetchall(), [("t1",)])
                self.assertEqual(candidate.execute("SELECT id FROM consent_grants WHERE revoked_at IS NULL").fetchall(), [])
                self.assertEqual(candidate.execute("SELECT entity_id FROM deletion_records").fetchall(), [("u1",)])
                with self.assertRaises(sqlite3.IntegrityError):
                    transaction(candidate, "INSERT INTO transcript_units VALUES('u1','s1','g1','a1','e1',10,20,'alpha')")
                validate(candidate)

    def test_process_exit_before_commit(self):
        child = """
import sqlite3, os, sys
db = sqlite3.connect(sys.argv[1])
db.execute('BEGIN IMMEDIATE')
db.execute("INSERT INTO bookmarks VALUES('lost','s1',30,'uncommitted')")
db.execute("DELETE FROM search_documents")
os._exit(42)
"""
        result = subprocess.run([sys.executable, "-c", child, str(self.path)], timeout=10)
        self.assertEqual(result.returncode, 42)
        with closing(connect(self.path)) as reopened:
            self.assertEqual(reopened.execute("SELECT id FROM bookmarks").fetchall(), [("b1",)])
            self.assertEqual(matches(reopened, "alpha"), [("u1",)])
            validate(reopened)

    def test_full_disk_sqlite_page_budget(self):
        pages = self.scalar("PRAGMA page_count")
        self.assertEqual(self.scalar(f"PRAGMA max_page_count={pages}"), pages)
        with self.assertRaises(sqlite3.OperationalError) as err:
            transaction(self.db, """
                DELETE FROM search_documents;
                INSERT INTO bookmarks VALUES('full','s1',1,hex(zeroblob(1048576)));
            """)
        self.assertEqual(err.exception.sqlite_errorcode, sqlite3.SQLITE_FULL)
        self.assertEqual(matches(self.db, "alpha"), [("u1",)])
        validate(self.db)

    def test_orphan_staged_corrupt_missing_and_unsafe_chunk(self):
        root = self.root / "chunks"
        root.mkdir()
        for name, data in (("ok", b"abc"), ("corrupt", b""), ("orphan", b"orphan")):
            (root / name).write_bytes(data)
        digest = hashlib.sha256(b"abc").hexdigest()
        with self.db:
            for seq, name in enumerate(("ok", "missing", "corrupt")):
                self.db.execute(
                    "INSERT INTO audio_chunks VALUES(?,'a1',?,?,?,16000,1,1,?,?,3,'staged')",
                    (name, seq, seq, seq + 1, name, digest))
        self.reject("INSERT INTO audio_chunks VALUES('x','a1',5,1,3,16000,1,1,NULL,NULL,0,'staged')")
        self.reject("INSERT INTO audio_chunks VALUES('x','a1',5,100,101,16000,1,1,NULL,NULL,0,'staged')")
        self.assertEqual(reconcile(self.db, root), ["orphan"])
        self.assertEqual(self.db.execute("SELECT state FROM audio_chunks ORDER BY seq").fetchall(),
                         [("ready",), ("failed",), ("failed",)])
        (root / "link").symlink_to(self.path)
        for unsafe in ("../live.sqlite", "link", "/tmp/x"):
            with self.db:
                self.db.execute("UPDATE audio_chunks SET path=? WHERE id='ok'", (unsafe,))
            with self.assertRaisesRegex(ValueError, "unsafe path"):
                reconcile(self.db, root)
        self.assertTrue((root / "orphan").exists())


if __name__ == "__main__":
    print(f"Python {sys.version.split()[0]} SQLite {sqlite3.sqlite_version} migration SHA256", flush=True)
    for sql in (BASE, SUPPLEMENT, GUARDS):
        print(hashlib.sha256(sql.encode()).hexdigest(), flush=True)
    unittest.main(verbosity=2)
