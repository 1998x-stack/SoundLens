# Audio architecture
A01–A04. Core Audio Process Tap candidate for authorized external audio, AVAudioEngine mic, ScreenCaptureKit fallback only after explicit permission. One accepted source epoch at a time. Browser tabs may not be separable. Thought switch preflight mic, pause supported media only, close external epoch, switch mic, persist thought, restore external source; resume only if app paused same media and user did not change it. Live meetings cannot pause; missed audio explicit. No blind global toggle/private API or silent mic fallback.
A02 digital audio resample/VAD without default NS/AEC/AGC; mic optional native voice processing; paired experiments before enabling extra processing. VAD gates optional work, never silently deletes captured speech; AEC requires reference. Pre-roll 300ms/hangover 500ms proposed. Model format negotiated. 
A03 bounded temporary chunks outside DB; proposed CAF PCM 30s, checkpoint 1s, hash, atomic rename, file-first reconciliation; raw writer independent of ASR. Retain only until durable required ASR/refinement, references and readers complete; optional speaker/AI failure cannot indefinitely block cleanup. Explicit bounded failure retention. Text-only default; audio archive opt-in. Disk preflight, graceful stop, gaps recorded.
A04 SessionController actor owns Idle/Recording/Paused/Finalizing/Saved and independent source/ASR/AI/window states. Source transition journal, generations, exclusive lease, monotonic timeline, sleep/device gaps. Stop preempts switch; stale callbacks rejected. Realtime callback preallocated bounded ring, no allocation/blocking/SQL/network. Tests: 1000 switches/kills proposed, disk full, permissions, stale callbacks, sleep, 1/8/24h; no simultaneous accepted frames or unauthorized resume.

## Transition contract
| State | Event | Next | Guard/action |
|---|---|---|---|
| Idle | start | Recording/external | explicit permission, disk preflight, acquire lease |
| Recording/external | N | Recording/external | atomic segment close/open |
| Recording/external | T | SwitchingToThought | preflight mic; journal intent |
| SwitchingToThought | success | Recording/thought | close old epoch before accepting new |
| SwitchingToThought | failure | Recording/external or Paused | restore authorized source or record gap |
| Recording/thought | T | RestoringExternal | finalize thought and close mic epoch |
| RestoringExternal | success | Recording/external | conditional media resume |
| RestoringExternal | failure | Paused | explicit gap and error |
| Recording/* | pause | Paused | close source, persist thought if active |
| Paused | resume | Recording | revalidate authorization and acquire new epoch |
| any active | stop | Finalizing | invalidate generation, stop source, drain writer |
| Finalizing | durable completion | Saved | commit text or explicit incomplete status |
| any active | permission/device failure | Paused or Finalizing | invalidate lease, gap, no fallback |
Unlisted events reject or idempotent no-op; stop dominates late completions. Recovery never restarts capture automatically. Frame contract: epoch, sequence, monotonic start, sample count, format, owned buffer. Ring overflow records exact known loss or unknown interval and controlled stop if persistent. Media token stores identity, generation, pausedByApp, prior playing state; resume only after recheck. Test every row plus stale generation and repeated command.
