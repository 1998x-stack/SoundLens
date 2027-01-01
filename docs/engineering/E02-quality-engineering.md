# E02 — Evidence-driven quality engineering

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should algorithm and engineering changes demonstrate quality?
Alternatives: A manual experience; B standard automated tests; C fixed benchmarks; D continuous monitoring; D+ evidence-driven quality engineering, continuous evaluation and hard release gates.
Answer: D+ — 证据驱动质量工程 + 持续评价 + 强制发布门槛。

## Consequences
Preserve all 29 prior ADRs. Seven layers: unit/property, integration, algorithm benchmarks, E2E, fault injection, endurance, release gates. Authorized public and real-world audio, grouped development/validation/held-out splits without leakage; proposed 12h scenario corpus and 200 retrieval queries. Apple baseline versus Apple+optional HF, Apple+AI, combined; paired CER/WER/MER, terms, numbers, negation, formulas, timestamps, semantic preservation, latency and resource costs. Human-labeled atomic knowledge precision/recall, source support and resolution, scope and thought attribution; LLM judges supplementary only. NLTokenizer+BM25 baseline, field-weight and query ablations, Recall@K/MRR/nDCG/P95; no-AI core independently tested. Fault injection for network, invalid responses, disk, database, permissions, sleep, devices, crash, deletion races and restore. Seeded randomized tests and 1/4/8/24/72h tiered endurance. Versioned experiment records with Git SHA, dataset hash, model/prompt, environment, raw metrics, paired differences and reproducible commands; promote only on evidence without critical regression. Prior P06 targets retained; proposed additional targets and schedules require validation. Zero unauthorized transfer, credential leaks, silent data loss or resurrection; no release with failed mandatory gates. Lightweight local runner, CI fast checks, real Mac hardware tests, explicit paid API authorization. No sensitive corpus or credentials in Git. No benchmarks executed yet.
