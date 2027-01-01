# SoundLens engineering progress

P0 started from a2a55a2 on feat/soundlens-mvp. Its only delta from the
specified baseline 3ff8cdb is the interview export. No prior implementation,
dependency lock, or local journal was present. The export stays untouched.

P0-JOURNAL covers execution recovery. Three agents have disjoint audit,
SQLite and SDK scopes. Integration, GRDB, evidence and Git are primary-owned.
All twelve product gates remain NOT RUN. P1 waits for P0.

## Integrated preflight

P0 remains open. P1 through P7 have not started. The branch contains
reproducible probes only. The gate inventory in
[acceptance](../acceptance/gates.json) supersedes the initial snapshot above.

| Scope | Result | Boundary |
|---|---|---|
| Audit | 32 accepted ADRs, 16 specs and 92 concrete R/T pairs | 17 historical summaries, no exhaustive recovery claim |
| Execution | Journal, commit reconciliation and remote verification exercised | Single integration owner, local state ignored |
| Storage | 17 portable cases, Swift GRDB integration and one million synthetic units | No production store, portable archive or crash recovery UI |
| Native | Swift 6, arm64, macOS 26.0 deployment on macOS 27.4 | Runtime on macOS 26 remains untested |
| Recognition | English and Mandarin partials before end of input and final text | Synthetic clips, no accuracy or latency claims |
| Capture | Microphone and selected external process delivered signal in separate trials | Global capture remains inconclusive |
| UI and search | Panel focus, accessibility label, hotkey registration, tokenizer and BM25 exercised | No physical shortcut, VoiceOver workflow or relevance benchmark |

T-E02-3 and T-E04-3 have measured acceptance evidence. The other 90 remain
NOT RUN. G01 and G02 are BLOCKED, G11 FAIL and the other nine NOT RUN.
No credentialed signing, external inference, telemetry, model installation,
real corpus evaluation or endurance test was performed. Live probes kept
aggregate counts only. The full build toolchain, global audio and host
offline checks remain open. See the [handoff](HANDOFF.md).
