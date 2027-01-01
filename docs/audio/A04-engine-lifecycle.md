# A04 — engine-lifecycle

Status: Accepted; reconstructed from available interview summaries, 2027-01-01.

## Recovered QA
Question: What architecture should govern engine-lifecycle?

Answer: D+ 意图驱动 + 独占音源状态机 + 故障隔离.

## Consequences
Serialized coordinator, break-before-make, generation tokens, bounded workers, explicit gaps and rollback, no silent source changes; stop preempts switch.

Reconstructed summary, not verbatim QA. Later explicit amendments prevail. No benchmark claimed.
