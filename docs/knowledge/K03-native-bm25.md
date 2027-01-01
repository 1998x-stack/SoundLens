# K03 — Apple native tokenization and BM25

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should local Chinese and mixed-language knowledge retrieval work?
Alternatives: A default FTS5; B Apple native tokenization + BM25; C enhanced lexical retrieval; D hybrid embeddings; D+ benchmark-driven extensions.
Answer: B — Apple 原生分词 + BM25. User clarification: 注意考虑有无AI的情况；

## Consequences
Use Apple NLTokenizer as primary segmentation candidate and SQLite FTS5 BM25, with consistent indexing/query normalization. One canonical schema and rebuildable search projection for AI and no-AI modes. Index original transcripts, personal thoughts and segments without AI; index existing refined text and atomic knowledge when available, including after AI is disabled. No mandatory embeddings, external search server, extra tokenizer or LLM query rewriting. Preserve all 23 prior decisions. Validate mixed-language terms, short Chinese queries, punctuation, index consistency, offline behavior and retrieval quality on target macOS. Exact weights, fallback behavior and performance targets remain unvalidated proposals.
