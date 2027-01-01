# Native UI and UX
U01–U06. SwiftUI/AppKit NSPanel, MenuBarExtra; ambient capsule, focus/live caption and workspace share one state. Proposed sizes 260x48, 560x100, 380x560, 1100x760; adapt to screen/accessibility. Real waveform, timer, source, pause/stop, visible recording, no focus theft except deliberate input. Drag, per-display placement, unplug recovery, Spaces/fullscreen preference; hiding never stops capture. System colors, SF Symbols, reduced motion/transparency and VoiceOver.
Unified timeline: stable prefix and replaceable volatile suffix; pause autoscroll, jump live; source distinct from optional speaker and identity. Thoughts inline and independently searchable; AI artifacts show scope/model/revision/source. Proposed customizable Ctrl+Option+R/N/T; resolve conflicts, deduplicate repeat, explicit stop confirmation, no broad keyboard monitoring. Terminated app cannot listen; use authorized OS launch shortcut. Stop/pause finalize thought safely. U05 continuous AI stable deltas and intent events; optional speaker cues only; no key local core. U06 three-column library/list/detail; tags optional, BM25, raw/derived views, source text/time and playback only if retained. AI suggestions never silently move/merge/delete.
Tests: keyboard-only and VoiceOver, display removal, focus preservation, rapid repeat, no-key UI, stale updates; proposed shortcut P95 100ms (P06 150ms), warm startup 500ms, 60fps target.

## Interaction contract
| Event | UI response | Invariant |
|---|---|---|
| Start | permission preflight then visible timer | no recording indicator before actual capture |
| Hide | menu bar retains state | no capture change |
| N | new segment marker | same physical source epoch |
| T | switching indicator then thought | no dual source |
| Pause | paused timer and state | no accepted frames |
| Stop | confirmation then finalizing | no new capture |
| ASR partial | replace matching volatile range | stable prefix unchanged |
| AI unavailable | nonblocking status | native controls usable |
| Display removed | clamp panel to available screen | no focus steal |
Accessibility: keyboard focus order, spoken labels for icon controls, non-color status, dynamic text, reduced motion. Test with VoiceOver and actual multiple displays. Settings expose provider, model None default, retention default text-only, shortcuts, consent and backup. No fabricated waveform.
