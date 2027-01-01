# S01 — native-asr

Status: Accepted; reconstructed from available interview summaries, 2027-01-01.

## Recovered QA
Question: What architecture should govern native-asr?

Answer: A Apple SpeechAnalyzer Only + 本地 Hugging Face 小 ASR 精修.

## Consequences
Apple sole default live ASR; optional local small acoustic refiner, default None per S05. Model/runtime/license/OS support unvalidated.

Reconstructed summary, not verbatim QA. Later explicit amendments prevail. No benchmark claimed.
