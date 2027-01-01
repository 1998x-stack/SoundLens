# D03 — Open export and verified portability

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should user-owned knowledge remain readable, recoverable and portable?
Alternatives: A Markdown only; B Markdown and JSON; C SQLite backup; D iCloud sync; D+ open export, consistent backup, verified portability.
Answer: D+ — 开放导出 + 一致性备份 + 可验证迁移。

## Consequences
Preserve all 27 prior decisions. Markdown/TXT/versioned JSON/SRT/VTT exports, retained audio only; preserve IDs, timestamps, raw and derived versions, provenance and independent thoughts. Obsidian-compatible Markdown and manual Notion import first. SQLite online backup or equivalent consistent snapshot, external file leases, staged manifest and SHA-256 verification, atomic publication and bounded rolling retention. Proposed defaults daily on change, seven daily and four weekly snapshots, pre-migration backup; configurable. No credentials, temporary audio or model weights in routine backups. Portable ZIP bundle, validate paths, resource limits, checksums, schema, integrity and foreign keys before migration on a copy and confirmed replacement; preserve current library on failure. Rebuild FTS; prevent forgotten data resurrection using deletion records independent of restored snapshots; external copies remain outside guarantees. No mandatory cloud sync or automatic merging. No-AI export and restore fully supported. Exact format, retention defaults and benchmarks require validation.
