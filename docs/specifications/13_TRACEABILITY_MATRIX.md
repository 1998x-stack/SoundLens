# Traceability matrix
The status columns preserve the original baseline. For current results run `python3 tools/audit.py --matrix`. See the [execution protocol](../acceptance/README.md).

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

## V1.1 atomic baseline (92 IDs)
| Requirement | ADR | Constraint | Spec | Test | Status |
|---|---|---|---|---|---|
| R-P01-1 | P01 | Native live understanding | 01 | T-P01-1 | NOT RUN |
| R-P01-2 | P01 | Stable source IDs | 01 | T-P01-2 | NOT RUN |
| R-P01-3 | P01 | Semantic memory deferred | 01 | T-P01-3 | NOT RUN |
| R-P02-1 | P02 | Learning research priority | 01 | T-P02-1 | NOT RUN |
| R-P02-2 | P02 | Shared engine for meetings videos keynotes | 01 | T-P02-2 | NOT RUN |
| R-P03-1 | P03 | No-key capture ASR search | 01 | T-P03-1 | NOT RUN |
| R-P03-2 | P03 | Optional BYOK | 01 | T-P03-2 | NOT RUN |
| R-P03-3 | P03 | Scoped analysis | 01 | T-P03-3 | NOT RUN |
| R-P04-1 | P04 | Explicit capture consent | 03 | T-P04-1 | NOT RUN |
| R-P04-2 | P04 | Continuous logical session | 03 | T-P04-2 | NOT RUN |
| R-P04-3 | P04 | Metadata-only segment switch | 03 | T-P04-3 | NOT RUN |
| R-P05-1 | P05 | Independent thoughts | 03 | T-P05-1 | NOT RUN |
| R-P05-2 | P05 | Exclusive mic switch | 03 | T-P05-2 | NOT RUN |
| R-P06-1 | P06 | Reliability gate | 09 | T-P06-1 | NOT RUN |
| R-P06-2 | P06 | Recognition gate | 09 | T-P06-2 | NOT RUN |
| R-P06-3 | P06 | Privacy gate | 09 | T-P06-3 | NOT RUN |
| R-U01-1 | U01 | Native progressive panels | 02 | T-U01-1 | NOT RUN |
| R-U01-2 | U01 | VoiceOver and reduced motion | 02 | T-U01-2 | NOT RUN |
| R-U02-1 | U02 | No focus theft | 02 | T-U02-1 | NOT RUN |
| R-U02-2 | U02 | Hide keeps recording | 02 | T-U02-2 | NOT RUN |
| R-U02-3 | U02 | Display migration | 02 | T-U02-3 | NOT RUN |
| R-U03-1 | U03 | Replace volatile range | 02 | T-U03-1 | NOT RUN |
| R-U03-2 | U03 | Stable original text | 02 | T-U03-2 | NOT RUN |
| R-U03-3 | U03 | Separate speaker and source | 02 | T-U03-3 | NOT RUN |
| R-U04-1 | U04 | Custom shortcuts | 02 | T-U04-1 | NOT RUN |
| R-U04-2 | U04 | Deduplicate repeats | 02 | T-U04-2 | NOT RUN |
| R-U04-3 | U04 | Confirm stop | 02 | T-U04-3 | NOT RUN |
| R-U05-1 | U05 | Stable delta AI | 05 | T-U05-1 | NOT RUN |
| R-U05-2 | U05 | Intent triggers | 05 | T-U05-2 | NOT RUN |
| R-U05-3 | U05 | Separate thought authorization | 05 | T-U05-3 | NOT RUN |
| R-U06-1 | U06 | Local workspace | 05 | T-U06-1 | NOT RUN |
| R-U06-2 | U06 | Search without AI | 05 | T-U06-2 | NOT RUN |
| R-U06-3 | U06 | Playback only retained audio | 05 | T-U06-3 | NOT RUN |
| R-A01-1 | A01 | Exclusive source lease | 03 | T-A01-1 | NOT RUN |
| R-A01-2 | A01 | Conditional media resume | 03 | T-A01-2 | NOT RUN |
| R-A01-3 | A01 | Explicit gaps | 03 | T-A01-3 | NOT RUN |
| R-A02-1 | A02 | Minimal digital processing | 03 | T-A02-1 | NOT RUN |
| R-A02-2 | A02 | VAD does not delete speech | 03 | T-A02-2 | NOT RUN |
| R-A02-3 | A02 | AEC requires reference | 03 | T-A02-3 | NOT RUN |
| R-A03-1 | A03 | Recoverable chunks | 06 | T-A03-1 | NOT RUN |
| R-A03-2 | A03 | Text-only default | 06 | T-A03-2 | NOT RUN |
| R-A03-3 | A03 | Bounded failed retention | 06 | T-A03-3 | NOT RUN |
| R-A04-1 | A04 | Stop preempts switch | 03 | T-A04-1 | NOT RUN |
| R-A04-2 | A04 | Reject stale generation | 03 | T-A04-2 | NOT RUN |
| R-A04-3 | A04 | No blocking callback | 03 | T-A04-3 | NOT RUN |
| R-S01-1 | S01 | Apple primary | 04 | T-S01-1 | NOT RUN |
| R-S01-2 | S01 | Optional acoustic refinement | 04 | T-S01-2 | NOT RUN |
| R-S02-1 | S02 | Native partial final ranges | 04 | T-S02-1 | NOT RUN |
| R-S02-2 | S02 | No cross-epoch alignment | 04 | T-S02-2 | NOT RUN |
| R-S03-1 | S03 | Speaker optional | 04 | T-S03-1 | NOT RUN |
| R-S03-2 | S03 | Null identity valid | 04 | T-S03-2 | NOT RUN |
| R-S04-1 | S04 | Raw immutable | 04 | T-S04-1 | NOT RUN |
| R-S04-2 | S04 | AI derivative separate | 04 | T-S04-2 | NOT RUN |
| R-S05-1 | S05 | HF None default | 04 | T-S05-1 | NOT RUN |
| R-S05-2 | S05 | Verified explicit download | 04 | T-S05-2 | NOT RUN |
| R-S05-3 | S05 | One active auxiliary | 04 | T-S05-3 | NOT RUN |
| R-K01-1 | K01 | Incremental durable cursor | 05 | T-K01-1 | NOT RUN |
| R-K01-2 | K01 | DeepSeek Flash configurable preset | 05 | T-K01-2 | NOT RUN |
| R-K01-3 | K01 | Synthetic connection test | 05 | T-K01-3 | NOT RUN |
| R-K01-4 | K01 | Local empty key | 05 | T-K01-4 | NOT RUN |
| R-K02-1 | K02 | Atomic knowledge IDs | 05 | T-K02-1 | NOT RUN |
| R-K02-2 | K02 | Source-linked revisions | 05 | T-K02-2 | NOT RUN |
| R-K02-3 | K02 | No fabricated action owners | 05 | T-K02-3 | NOT RUN |
| R-K03-1 | K03 | Apple tokenizer | 05 | T-K03-1 | NOT RUN |
| R-K03-2 | K03 | BM25 | 05 | T-K03-2 | NOT RUN |
| R-K03-3 | K03 | Same index query normalization | 05 | T-K03-3 | NOT RUN |
| R-K04-1 | K04 | Local historical recall | 05 | T-K04-1 | NOT RUN |
| R-K04-2 | K04 | Scoped QA | 05 | T-K04-2 | NOT RUN |
| R-K04-3 | K04 | Abstain without evidence | 05 | T-K04-3 | NOT RUN |
| R-D01-1 | D01 | SQLite GRDB WAL | 06 | T-D01-1 | NOT RUN |
| R-D01-2 | D01 | Atomic text index commit | 06 | T-D01-2 | NOT RUN |
| R-D01-3 | D01 | Idempotent AI commit | 06 | T-D01-3 | NOT RUN |
| R-D02-1 | D02 | Least privilege | 07 | T-D02-1 | NOT RUN |
| R-D02-2 | D02 | No raw audio upload | 07 | T-D02-2 | NOT RUN |
| R-D02-3 | D02 | Keychain secrets | 07 | T-D02-3 | NOT RUN |
| R-D02-4 | D02 | Deletion prevents resurrection | 07 | T-D02-4 | NOT RUN |
| R-D03-1 | D03 | Open export | 06 | T-D03-1 | NOT RUN |
| R-D03-2 | D03 | Consistent backup | 06 | T-D03-2 | NOT RUN |
| R-D03-3 | D03 | Validated restore | 06 | T-D03-3 | NOT RUN |
| R-E01-1 | E01 | Swift 6 native | 08 | T-E01-1 | NOT RUN |
| R-E01-2 | E01 | Actor state | 08 | T-E01-2 | NOT RUN |
| R-E01-3 | E01 | Minimal dependencies | 08 | T-E01-3 | NOT RUN |
| R-E02-1 | E02 | Authorized corpus | 09 | T-E02-1 | NOT RUN |
| R-E02-2 | E02 | Paired held-out evaluation | 09 | T-E02-2 | NOT RUN |
| R-E02-3 | E02 | Release gates | 09 | T-E02-3 | NOT RUN |
| R-E03-1 | E03 | Adaptive resource pressure | 10 | T-E03-1 | NOT RUN |
| R-E03-2 | E03 | Bounded queues | 10 | T-E03-2 | NOT RUN |
| R-E03-3 | E03 | Local diagnostics | 10 | T-E03-3 | NOT RUN |
| R-E04-1 | E04 | Vertical slices | 11 | T-E04-1 | NOT RUN |
| R-E04-2 | E04 | Persistent journal | 11 | T-E04-2 | NOT RUN |
| R-E04-3 | E04 | Verified commits | 11 | T-E04-3 | NOT RUN |
| R-E04-4 | E04 | At most three subagents | 11 | T-E04-4 | NOT RUN |

## Test catalog

The [acceptance cases](../acceptance/cases.tsv) specify one fixture, procedure,
set of required observations and evidence type for each test above. The
[result index](../acceptance/results.json) links observed runs to code,
test paths and hashed evidence. An absent result means NOT RUN.
