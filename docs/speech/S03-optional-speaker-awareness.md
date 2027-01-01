# S03 — Optional lightweight acoustic speaker awareness

Status: Accepted, 2027-01-01.

## Interview question
How should SoundLens detect speaker changes and optionally attribute transcript spans?

## Alternatives
A basic acoustic features; B local embeddings and online clustering; C full pyannote diarization; D online clustering with full offline review; D+ lightweight embeddings with event-aware refinement.

## User decision
A — 基础声学特征识别。User clarification: 如果无法特定识别音色，也没有必要；音色识别是optional；不是核心功能;

## Consequences
Speaker awareness is optional and nonblocking. Basic pitch/MFCC/spectral features may be evaluated as change cues, not reliable identity evidence. Unknown or null speaker attribution is valid. No mandatory embedding model, diarization pipeline, persistent voiceprint database or identity recognition in MVP. U05 continuous AI may use reliable speaker cues when available but must operate without them. Explicit content-switch and Thought Capture events take precedence. Preserve P01–P06, U01–U06 (with this speaker-awareness refinement), A01–A04, S01–S02, text-only default retention, unified schema and BM25.

## Proposed acceptance
Disable or fail speaker processing without affecting capture, ASR, transcript persistence, search or AI. Never invent speaker identity. Evaluate false change detections and resource overhead before enabling acoustic cues. No benchmark has been executed.
