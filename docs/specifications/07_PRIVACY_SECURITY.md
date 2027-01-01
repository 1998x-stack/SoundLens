# Privacy and security
D02–D03. Explicit capture and visible recording state; least privilege TCC mic/system audio, verify usage descriptions/SDK, ScreenCaptureKit permission only if needed; no Full Disk Access or broad accessibility by default. OS permission not participant consent. Revocation stops affected capture and records gap; no silent fallback. 
Central PrivacyGateway checks endpoint, scope, consent revision, minimum necessary text immediately before dispatch; remote HTTPS, explicit loopback exception, no cross-origin credential forwarding. Keychain secrets never logs/exports/backups. Synthetic connectivity test only. Current text authorization, bounded historical scope, separate personal-thought authorization. Disable cancels queued/in-flight best effort; sent data cannot be recalled. No raw audio upload or default telemetry. Treat transcript/retrieved text as data; validate structured outputs and source IDs. System file protection first, optional app encryption deferred.
Deletion transaction invalidates derived artifacts, FTS, jobs, audio refs; preserve independent thoughts unless explicitly deleted. Backup ledger prevents resurrection; external exports/provider copies outside local control, no physical SSD erasure promise. User-controlled backup/export. Tests: denied/revoked permissions, endpoint redirects, secret scans, unauthorized scope, prompt injection, deletion/restore races, offline mode; zero unauthorized transfer/leaks/resurrection.

## Threat model
| Threat | Control | Negative test |
|---|---|---|
| unauthorized capture | explicit source lease + TCC | deny/revoke mid-session |
| confused deputy / scope leak | dispatch-time consent generation | revoke between enqueue and send |
| credential theft | Keychain + redaction + origin checks | redirect to different host |
| transcript prompt injection | data-only context, no tools | malicious transcript requests export |
| stale result resurrection | deletion generation + transaction | delete during inference |
| malicious backup | staged size/path/hash/schema validation | traversal, symlink, zip bomb |
| local sensitive logs | allowlisted structured fields | scan diagnostics for canary |
| external retention | disclose provider/export boundaries | verify no claim of remote erasure |
Trust boundaries: OS capture→local store→authorized provider; local endpoint not automatically trusted. No raw audio upload. Threat acceptance requires zero unauthorized bytes, not merely HTTP failure.
