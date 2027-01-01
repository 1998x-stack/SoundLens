# K04 — Local knowledge memory

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should SoundLens support durable cross-session knowledge memory?
Alternatives: A independent archives; B cross-session BM25; C BM25 plus on-demand QA; D automatic long-term memory; D+ local memory, on-demand AI and controlled historical retrieval.
Answer: D+ — 本地知识记忆 + 按需 AI 理解 + 受控历史召回。

## Consequences
Reuse canonical SQLite data, atomic knowledge, original transcripts, personal thoughts and Apple native tokenization/BM25. Cross-session search works offline without AI; existing AI artifacts remain accessible when AI is disabled. On-demand source-grounded AI QA uses bounded, authorized retrieval scope; personal thoughts require separate remote authorization. Preserve independent thoughts and revisions; no automatic merging or mutation during QA. No mandatory vector database, graph or separate memory framework. Default text-only retention means references resolve to text and timestamps, playback only if audio retained. Preserve all prior 24 decisions. Benchmark targets and exact implementation remain unvalidated.
