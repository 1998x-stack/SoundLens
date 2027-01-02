# SoundLens development build

The app builds and launches on arm64 macOS 27.4 targeting macOS 26.0.
File-to-panel transcription, search and cleanup have run on licensed audio.
Real microphone and system recording in this app are still unverified.
See [coverage](COVERAGE.md) and [gate inventory](../acceptance/gates.json).
After recovery from 92a229e, 69 of 92 cases have scoped results and 23 remain NOT RUN.
G01 passed. G09 and G11 failed, G10 is unrun and the other eight gates are blocked. No tag or distribution release.

| Slice | Capability | Evidence |
|---|---|---|
| P1–P2 | Native no-key pipeline, recovery and archive replay | P1-NATIVE, P2-REPLAY |
| P3 | Floating panel, segments, shortcuts, local playback | P3-UI, P3-CONTROLS |
| P4 | Export, backup, deletion and search | P4-PORTABLE |
| P5 | Consent, Keychain, cited derivatives, job recovery | P1-GATEWAY, P5-JOBS, P5-APP |
| P7 | Clean package, isolated search and UI, command races and milestone replay | P7-VERIFY, P7-LOCAL, P7-VIEWS, P7-CONTROL, P7-REPLAY |
| P6 | Resource controls, kill recovery, long input, scope checks, offline note edits | P6-RESOURCE, P6-FAULT, P6-LONG, P6-AIQA, P6-SOURCES, P6-EDIT |

## Historical P0 engineering progress

P0 started from a2a55a2 on feat/soundlens-mvp. Its only delta from the
specified baseline 3ff8cdb is the interview export. No prior implementation,
dependency lock, or local journal was present. The export stays untouched.

P0-JOURNAL covers execution recovery. Three agents have disjoint audit,
SQLite and SDK scopes. Integration, GRDB, evidence and Git are primary-owned.
At startup all twelve product gates were NOT RUN. P1 waits for P0.

## Integrated preflight

P0 remains open. P1 through P7 have not started. The branch contains
reproducible probes only. The gate inventory in
[acceptance](../acceptance/gates.json) supersedes the initial snapshot above.

| Scope | Result | Boundary |
|---|---|---|
| Audit | 32 accepted ADRs, 16 specs and 92 concrete R/T pairs | 17 historical summaries, no exhaustive recovery claim |
| Execution | Journal, commit reconciliation and remote verification exercised | Single integration owner, local state ignored |
| Storage | 17 portable cases, Swift GRDB integration and one million synthetic units | No production store, portable archive or crash recovery UI |
| Native | Swift 6 arm64 builds with SDKs 26.5 and 27.3 targeting macOS 26.0 | Runtime on macOS 26 remains untested |
| Recognition | English and Mandarin partials before end of input and final text | Synthetic clips, no accuracy or latency claims |
| Capture | Microphone, selected process and synchronized global tap each delivered nonzero buffers | No production recording or long-session guarantees |
| UI and search | Panel focus, accessibility label, physical shortcut delivery, tokenizer and BM25 exercised | VoiceOver navigation and relevance benchmark pending |

T-E02-3, T-E04-3, T-D01-1 through T-D01-3, T-D02-4 and the three T-K03
cases have measured acceptance evidence. The other 83 remain
NOT RUN. G01 and G02 are BLOCKED, G11 FAIL and the other nine NOT RUN.
No credentialed signing, external inference, telemetry, model installation,
real corpus evaluation or endurance test was performed. Live probes kept
aggregate counts only. Full Xcode, interactive and host
offline checks remain open. See the [handoff](HANDOFF.md).

## January 3 file endurance checkpoint

The [second four-hour attempt](../../evidence/P6-FOUR.json) processed
230,400,000 frames and 2,878 indexed finals over 14,402.006 s.
[The tier reviewer](../../tools/monitor_tiers.py) confirmed two completed
durations. The eight-hour attempt was running at this checkpoint.
See [the handoff](HANDOFF.md) for the live status command. These are
controlled file runs. G10 remains open.
