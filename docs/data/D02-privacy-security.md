# D02 — Local-first privacy and security

Status: Accepted, 2027-01-01.

## Interview QA
Question: How should privacy and security coexist with continuous AI?
Alternatives: A offline only; B local storage and API key; C per-request consent; D enhanced encryption; D+ local-first, scoped authorization, minimal transfer.
Answer: D+ — 本地优先 + 分级授权 + 最小传输。

## Consequences
Preserve all 26 prior decisions. Least-privilege macOS permissions, explicit capture and visible recording state, Keychain credentials, no raw audio upload, no external telemetry by default. Central PrivacyGateway checks provider, scope, consent revision and minimum necessary text immediately before dispatch. Current text requires authorization; historical retrieval is bounded; personal thoughts require separate authorization. No AI mode retains all local core functionality. Cancel pending requests on revocation; already transmitted data cannot be recalled locally. HTTPS remote endpoints, explicit loopback exception, no cross-origin credential forwarding, synthetic connectivity tests. Default text-only retention, bounded temporary audio recovery, consistent deletion of derived data and indexes, prevent stale jobs resurrecting deleted content, preserve independent thoughts unless explicitly deleted. Treat transcripts and retrieved text as untrusted data; validate AI outputs. System file protection first; optional database encryption deferred. Backup/export/provider copies require separate deletion handling; no promise of physical erasure. Security benchmarks and macOS permissions remain untested.
