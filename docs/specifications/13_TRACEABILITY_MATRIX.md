# Traceability matrix
Initial ADR-level mapping; expand each semicolon-separated constraint into individual requirement IDs, code paths, test IDs and evidence before release. All implementation/evidence currently NOT RUN.

| ADR | Requirements | Spec sections | Acceptance | Status |
|---|---|---|---|---|
| P01 | native local real-time understanding; stable provenance; staged memory | 01 | E2E product | NOT RUN |
| P02 | learning/research plus meetings/video/keynote | 01 | scenario E2E | NOT RUN |
| P03 | no-key core; scoped optional AI | 01,05 | offline and BYOK E2E | NOT RUN |
| P04 | explicit capture; continuous session; segment shortcut | 01,03 | state transitions | NOT RUN |
| P05 | independent thoughts; exclusive source | 01,03 | thought switch | NOT RUN |
| P06 | quality hard gates | 09,12 | gate report | NOT RUN |
| U01 | native progressive UI accessibility | 02 | UI/VoiceOver | NOT RUN |
| U02 | floating geometry and no focus theft | 02 | display/focus | NOT RUN |
| U03 | stable/volatile timeline; provenance | 02,04 | revision UI | NOT RUN |
| U04 | custom shortcuts; dedup; stop confirmation | 02 | repeat/race | NOT RUN |
| U05 | incremental AI; optional speaker | 05 | scope/event | NOT RUN |
| U06 | local workspace and BM25 | 02,05 | offline search | NOT RUN |
| A01 | exclusive source; safe media restore | 03 | source epoch | NOT RUN |
| A02 | minimal source-aware processing | 03 | paired audio | NOT RUN |
| A03 | recoverable chunks; text-only default | 03,06 | kill/cleanup | NOT RUN |
| A04 | actor lifecycle; realtime ring | 03,08 | race/fault | NOT RUN |
| S01 | Apple default; optional acoustic refiner | 04 | paired ASR | NOT RUN |
| S02 | native streaming; boundaries; versioning | 04 | latency/alignment | NOT RUN |
| S03 | optional speaker; null valid | 04 | disable/fail | NOT RUN |
| S04 | raw plus AI derivative | 04 | fidelity | NOT RUN |
| S05 | HF None; verified lazy model | 04 | download/pressure | NOT RUN |
| K01 | incremental cursor; DeepSeek preset; test connection | 05 | idempotence/provider | NOT RUN |
| K02 | atomic source-linked knowledge | 05 | precision/provenance | NOT RUN |
| K03 | NLTokenizer BM25 unified schema | 05 | retrieval | NOT RUN |
| K04 | local memory; scoped QA | 05 | recall/scope | NOT RUN |
| D01 | GRDB transactional lifecycle | 06 | DB fault | NOT RUN |
| D02 | least privilege; minimal transfer | 07 | privacy adversarial | NOT RUN |
| D03 | open export; verified backup | 06,07 | restore/migration | NOT RUN |
| E01 | Swift modular actor architecture | 08 | build/concurrency | NOT RUN |
| E02 | real corpus and gates | 09 | benchmark | NOT RUN |
| E03 | adaptive resources; recovery | 10 | endurance | NOT RUN |
| E04 | persistent delivery and release | 11,12,14 | checkpoint/release | NOT RUN |

