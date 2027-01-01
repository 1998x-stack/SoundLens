# S05 — Native-first optional model lifecycle

Status: Accepted, 2027-01-01.

## Question
How should Apple speech assets and optional local ASR models be managed?

## Alternatives
A Apple only; B bundled model; C automatic initial downloads; D user-managed multiple models; D+ native-first optional model with lazy loading.

## Decision
D+ — Apple 原生优先 + 单一可选小模型 + 按需加载。
User clarification: Apple 原生优先； setting中默认无hugging face 模型，其他模型可选；

## Consequences
Default auxiliary model is None. No bundled or automatically downloaded Hugging Face model. User explicitly selects an approved candidate; at most one active auxiliary ASR model. Pin revision, verify hashes and license, download transactionally, load lazily and unload under resource pressure. Apple assets use system APIs. Auxiliary failure must not block native transcription. Preserve all prior decisions, including text-only default retention, optional speaker awareness, raw Apple transcript plus AI derivatives, Thought Capture, continuous AI, unified schema and BM25. Exact candidate, runtime and quantization remain unvalidated.

## Proposed tests
Offline native recognition after required assets installed, interrupted download, corrupt weights, memory pressure, model rollback, paired accuracy and resource benchmarks. No benchmark executed.
