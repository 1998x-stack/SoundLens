# D01 — Transactional local storage

Status: Accepted, 2027-01-01.

## Interview QA
Question: Which local persistence architecture supports continuous capture, ASR, AI and knowledge retrieval?
Alternatives: A files; B SwiftData/Core Data; C SQLite C API; D SQLite + GRDB; D+ transactional lifecycle.
Answer: D+ — SQLite + GRDB + 事务化生命周期。

## Consequences
Single canonical SQLite database, GRDB DatabasePool/WAL, foreign keys, versioned DatabaseMigrator migrations, rebuildable Apple-tokenized FTS5 BM25 projection. Unified AI/no-AI schema. Preserve original Apple transcripts, independent revisions, optional speaker annotations, thoughts, atomic knowledge and source references. Persist AI jobs and cursors; commit results, references, index and cursor atomically with idempotency and revision checks; network outside transactions. Audio files outside SQLite, recoverable staging and reconciliation, default text-only retention after required processing. Keychain credentials. No SQL in realtime callback. Preserve all 25 prior decisions. Exact schema, durability settings, migration compatibility and benchmarks require implementation validation.
