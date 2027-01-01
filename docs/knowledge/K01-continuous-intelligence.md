# K01 — Continuous incremental intelligence

Status: Accepted, 2027-01-01.

Question: How should continuous AI understand new transcripts with bounded context?

Alternatives: A manual; B periodic full; C periodic incremental; D intent events; D+ incremental + intent + hierarchical context.

Decision: D+. User requirements: 默认deepseek flash model; 需要 API KEY 填入（对于本地模型，也可能是空的）；需要测试模型连通性；

Use DeepSeek Flash as default recommended preset; exact provider model ID requires verification. Configurable OpenAI-compatible endpoint/model, Keychain credentials, optional empty key for local endpoints, explicit connectivity test and authorization before remote text transfer. No automatic remote calls before enablement. Stable transcript deltas, bounded context, intent events, versioned knowledge, source references, durable cursor and idempotent commits. Preserve no-AI mode, raw Apple transcript, text-only retention, optional speaker awareness and optional ASR model default None. Proposed timing and benchmarks remain unvalidated.
