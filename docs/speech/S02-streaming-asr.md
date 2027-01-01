# S02 — Native streaming, event-aware boundaries and adaptive refinement

Status: Accepted, 2027-01-01. Source: user confirmation in SoundLens interview.

## Question
How should continuous audio become low-latency, stable, nonduplicated text?

## Alternatives
A fixed chunks; B overlapping windows; C VAD dynamic chunks; D Apple native streaming; D+ native streaming with event-aware boundaries and adaptive refinement.

## Decision
User selected D+. Preserve P01–P06, U01–U06, A01–A04 and S01. S01 uses Apple SpeechAnalyzer as primary ASR plus a small locally deployed Hugging Face ASR model for refinement; model selection remains open.

## Constraints
- Native volatile/final results; replace by time range rather than append blindly.
- Separate audio frames, recognition windows and content segments. Explicit shortcut boundaries take priority over inferred topic boundaries.
- Exclusive source epochs prevent cross-source attribution; Thought Capture pauses supported media and resumes safely.
- Version original and refined transcripts; align by timestamps and text; do not assume disagreement proves refinement is better.
- Continuous AI consumes stable text and revision events; no-key mode retains local ASR, thoughts, schema and BM25.
- Default text-only retention: delete temporary audio only after required ASR, speaker processing, durable commit and dependent readers complete. No silent loss under backlog.

## Proposed validation (not measured)
Compare native baseline, dynamic windows, overlap, selective refinement and context isolation; test CER/MER, latency, terminology recall, source attribution, duplicate commits, 1/4/8/24h sessions and fault recovery. Initial targets: first visible P95 <=2s, stable P95 <=5s, clean Mandarin CER <=8%, mixed MER <=15%. Calibrate on fixed hardware and authorized corpus.

## Open issues
Exact refinement model, thresholds, window sizes, macOS compatibility and runtime licensing require experiments. S03 speaker diarization is not yet accepted.
