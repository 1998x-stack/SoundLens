# Master specification
Baseline: b935df48012c42cfd1196dde71cca15de9599633. All 32 accepted ADRs remain normative; later explicit amendments prevail. This is a consolidated implementation baseline, not evidence of implementation. MUST denotes accepted constraints; proposed numeric targets require calibration, never silently relax a gate.
- [00_MASTER_SPEC](00_MASTER_SPEC.md)
- [01_PRODUCT_REQUIREMENTS](01_PRODUCT_REQUIREMENTS.md)
- [02_UI_UX_DESIGN](02_UI_UX_DESIGN.md)
- [03_AUDIO_ARCHITECTURE](03_AUDIO_ARCHITECTURE.md)
- [04_SPEECH_INTELLIGENCE](04_SPEECH_INTELLIGENCE.md)
- [05_KNOWLEDGE_INTELLIGENCE](05_KNOWLEDGE_INTELLIGENCE.md)
- [06_DATA_ARCHITECTURE](06_DATA_ARCHITECTURE.md)
- [07_PRIVACY_SECURITY](07_PRIVACY_SECURITY.md)
- [08_NATIVE_ENGINEERING](08_NATIVE_ENGINEERING.md)
- [09_QUALITY_ENGINEERING](09_QUALITY_ENGINEERING.md)
- [10_RUNTIME_RELIABILITY](10_RUNTIME_RELIABILITY.md)
- [11_IMPLEMENTATION_ROADMAP](11_IMPLEMENTATION_ROADMAP.md)
- [12_RELEASE_ENGINEERING](12_RELEASE_ENGINEERING.md)
- [13_TRACEABILITY_MATRIX](13_TRACEABILITY_MATRIX.md)
- [14_CODEX_EXECUTION_PROMPT](14_CODEX_EXECUTION_PROMPT.md)
- [15_CROSS_ADR_AUDIT](15_CROSS_ADR_AUDIT.md)
SoundLens is a native, local-first, real-time audio understanding and personal knowledge system. No AI is a complete product mode. Raw Apple text remains independently durable; derived revisions never silently replace it. Default text-only retention, optional HF and speaker awareness, explicit authorization, no mandatory cloud or vector DB. See traceability and audit for precedence. Open decisions: exact SDK compatibility, model ID/runtime, thresholds, schema and hardware budgets. Record blockers rather than fabricate results.

## V1.1 contract hierarchy
ADR > accepted amendment > specification > implementation. Requirement IDs and tests in 13 are normative traceability identifiers; new schema/interface details are proposed engineering contracts subject to feasibility. Every change records affected IDs, evidence and migration impact. NOT RUN is not PASS. No runtime release claim.
