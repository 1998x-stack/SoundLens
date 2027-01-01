"""One-million-unit correctness check. Synthetic data only, no ranking claims."""
from contextlib import closing
from pathlib import Path
import shutil
import tempfile

from test_storage import connect, matches, migrate, transaction, validate

TOTAL = 1_000_000
BATCH = 10_000


def exercise(path):
    if shutil.disk_usage(path.parent).free < 4 * 1024**3:
        raise RuntimeError("need 4 GiB free for disposable library")
    with closing(connect(path)) as db:
        migrate(db)
        transaction(db, f"""
            INSERT INTO sessions(id,created_at,state) VALUES ('s',0,'saved');
            INSERT INTO segments VALUES ('g','s',0,{TOTAL},'scale');
            INSERT INTO source_intervals VALUES ('a','s',1,'external',0,{TOTAL});
        """)
        for first in range(0, TOTAL, BATCH):
            with db:
                db.execute("BEGIN IMMEDIATE")
                db.execute("""
                    WITH RECURSIVE ids(n) AS (
                        VALUES (?) UNION ALL SELECT n+1 FROM ids WHERE n+1 < ?
                    )
                    INSERT INTO transcript_units
                    SELECT 'u'||n,'s','g','a','e'||n,n,n+1,'term'||n FROM ids
                    """, (first, first+BATCH))
                db.execute("""
                    INSERT INTO search_documents(entity_id,kind,revision,title,body,tokenizer_version)
                    SELECT id,'unit',id,'',original,'synthetic' FROM transcript_units
                    WHERE segment_id='g' AND start_ns>=? AND start_ns<?
                    """, (first, first+BATCH))
        db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    with closing(connect(path)) as db:
        for table in ("transcript_units", "search_documents"):
            size, = db.execute(f"SELECT count(*) FROM {table}").fetchone()
            print(table, size)
            if size != TOTAL:
                raise ValueError("lost rows")
        for step in ("reopen", "rebuild"):
            if step == "rebuild":
                transaction(db, "INSERT INTO search_fts(search_fts) VALUES ('rebuild')")
            for i in [0, BATCH-1, BATCH, TOTAL//2, TOTAL-1]:
                if matches(db, f"term{i}") != [(f"u{i}",)]:
                    raise ValueError("projection mismatch")
            validate(db)
            print(step, "integrity, FK, external-content FTS and five boundary lookups OK")
        transaction(db, "DELETE FROM transcript_units WHERE id='u999999'")
        if matches(db, "term999999") or matches(db, "term999998") != [("u999998",)]:
            raise ValueError("deletion drift")
        print("deleted final hit, retained neighbor")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as scratch:
        exercise(Path(scratch)/"scale.sqlite")
