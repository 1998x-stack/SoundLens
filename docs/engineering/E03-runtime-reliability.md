# E03 — Runtime performance and reliability

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should SoundLens remain responsive, resource-efficient and recoverable throughout long sessions, with or without AI?
Alternatives: A native defaults; B fixed budgets; C dynamic resource scheduling; D maximum throughput; D+ real-time first, adaptive resource budgets, recoverable execution and local observability.
Answer: D+ — 实时优先 + 自适应资源预算 + 可恢复执行 + 本地可观测性。

## Consequences
Preserve all 30 prior ADRs. Prioritize capture and durable writes, native ASR and responsive controls over optional HF/AI and maintenance. Preallocated bounded realtime buffers; no blocking, allocation or IO in callbacks. Event-driven memory pressure, thermal and power signals; Normal/Constrained/Critical/Recovery policy with hysteresis; defer optional work, unload optional models, never silently discard data or change source. Explicit gaps and controlled stop if core safety fails. Bounded queues, context, retries, disk and logs; durable jobs with input revisions, generations, leases and idempotent local commits; remote retries may duplicate charges. Recover committed data, never automatically resume capture without authorization. Text-only retention remains default, temporary audio retained only as needed under prior policy. OSLog and OSSignposter, local diagnostics and user-initiated redacted export, no default telemetry or sensitive text/credentials in logs. Measure app and system incremental CPU/memory/energy, latency, queue depth, dropped frames and recovery on representative Apple Silicon; independently test no-AI, remote and local AI. Proposed idle CPU <=1% single-core equivalent, app memory <=150 MB idle and <=400/500 MB native/remote recording, partial P95 <=2s, stable <=5s, shortcut feedback P95 <=100ms, RTF <=0.7, crash unpersisted audio loss target <=2s; validate definitions and feasibility, not measured guarantees. Tiered 1/4/8/24/72h tests, paired profiling and regression gates per E02. No custom OS scheduler, mandatory daemon, remote monitoring or unbounded retries. No benchmarks executed yet.
