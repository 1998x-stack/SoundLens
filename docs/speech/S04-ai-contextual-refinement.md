# S04 — Apple native transcription + AI contextual refinement

Status: Accepted, 2027-01-01.

## Question
How should SoundLens refine Chinese, mixed-language and technical transcripts?

## Alternatives
A Apple raw transcript; B local rules and terminology; C full local ASR refinement; D AI contextual refinement; D+ hybrid faithfulness-first refinement.

## User decision
D — AI 上下文文本精修。补充要求：APPLE 原始转写 + AI。

## Constraints
Preserve Apple final transcript independently. AI edits are versioned derivatives, not verified acoustic evidence. No mandatory custom terminology, ITN or punctuation engine. Retain S01–S02 optional local acoustic refinement; exact model remains open. No-key mode preserves native transcription, Thought Capture, text storage and BM25. AI-enabled mode supports continuous contextual refinement and knowledge extraction with authorized text. S03 speaker awareness is optional and non-core. Preserve P01–P06, U01–U06, A01–A04 and S01–S03, including default text-only retention and unified schema.

## Proposed validation
Compare raw and AI-refined transcripts for CER/MER, terminology, numeric and formula fidelity, introduced errors and revision provenance. Never silently overwrite raw text. No benchmark executed.
