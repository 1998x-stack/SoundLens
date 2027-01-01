# Native preflight

Run from the repository root on an interactive Apple Silicon Mac. These checks use Command Line Tools, a macOS 26 deployment target, Swift 6 and ad hoc signatures. Record the runtime separately with `sw_vers`, `uname -m`, `xcrun swiftc --version`, `xcrun --show-sdk-version`, `xcode-select -p` and `xcodebuild -version`. The deployment target alone cannot establish behavior on macOS 26 hardware.

## No live input

- `Preflight/SDK/live.sh` builds the permission-capable probe and verifies its signature without launching it.
- `python3 Preflight/SDK/run.py` builds a separate sandboxed app and checks its signed entitlements and deployment target. It runs with no microphone or network-client entitlement. It uses local Samantha and Tingting voices to make two disposable synthetic files. No asset installation is requested.
- The synthetic test briefly shows a non-activating SwiftUI panel, checks focus, visibility and an accessibility label, registers and unregisters Control-Option-Shift-9, and runs mixed-language NLTokenizer and SQLite FTS5 BM25 search. Use a foreground application and keep focus stable. Reserve the test shortcut for this check.
- For en-US and zh-CN it requires installed locales and nonempty partial and final results with valid ranges from SpeechAnalyzer on each file. AssetInventory may report `supported` while installedLocales includes that locale. Inspect both observations and actual results. Counts vary. Missing locale, fixture, results or UI capability makes the command fail. A separate host-disconnected run is still required to verify offline availability across system services.
- These checks exclude physical shortcut delivery, VoiceOver navigation, reduced-motion interaction, multi-display migration, accuracy, live ASR timing, Xcode distribution, notarization and installation.

## Live tests require explicit authorization

Use an isolated room and authorized audio only. The probe uses a temporary unsandboxed app with dedicated microphone and system audio purpose strings. Allow or deny macOS dialogs yourself. TCC may prompt again for a new ad hoc build. There is no TCC reset or alternate source. Use a new authorized run to test changed permissions.

- `Preflight/SDK/live.sh --live-counts` requests microphone access if undetermined, runs AVAudioEngine for two seconds if authorized, stops and removes the tap, then independently tests a private, unmuted global Core Audio Process Tap for two seconds.
- `Preflight/SDK/live.sh --system-count` skips microphone access and starts a local spoken count during the system tap. Keep a permitted output device active. The probe leaves volume unchanged.

Only aggregate counts leave the callbacks. No devices, samples, transcripts or audio files are logged or sent. The first buffer in each delivered list is checked for any nonzero byte. This distinguishes missing or zero-filled input from nonzero delivery. It cannot identify the source of those bytes, verify speech quality or prove that a silent result means denial. Zero or missing signal, explicit denial, setup errors and cleanup errors produce a nonzero command exit. The outer alarm also bounds waits for permission.

A successful live test applies only to this ad hoc probe. The product still requires a separate sandbox entitlement review, TCC denial and revocation tests, and authorized distribution validation.

### Isolated external process

With permission, run `Preflight/SDK/live.sh --isolated-tone`. The probe
starts a separate output-only process at low amplitude, waits for its
player clock to advance and resolves that child's PID to a Core Audio
process object. Only the child is selected. An unknown process stops the
test. There is no microphone or global fallback. The player starts muted. After AudioDeviceStart returns successfully, the
parent sends a one-byte trigger over a pipe. The child unmutes the 440 Hz
signal for two seconds, confirms that the player clock advanced and stays
alive until the parent closes the pipe. Capture is requested for two seconds. System volume
is unchanged. The test checks buffer delivery, not spectral fidelity.
The earlier global probes remain separate observations.

### Streaming check

The synthetic probe negotiates a format with SpeechAnalyzer, converts each
fixture and paces input using its frame duration. The AsyncStream holds at
most eight 100 ms buffers. Dropped or terminated input fails the run. Each
locale must produce a nonempty partial before end of input and at least
one final. This exercises the streaming API on synthetic speech. It cannot
measure end-to-end live recognition latency or held-out accuracy.

### Global comparison

`Preflight/SDK/live.sh --global-tone` explicitly requests a **global**
system audio tap while the same output fixture is active. Other applications
can contribute audio. Use only with fresh confirmation of safe conditions.
The microphone stays off. The trigger waits for setup, including any initial permission dialog.
A silent result or expired fixture is inconclusive. The app never retries
with a different source.

## Independent checks

- `Preflight/SDK/compatibility.sh macosx26.5` and
  `Preflight/SDK/compatibility.sh macosx` compile both native audio and
  speech probes without launching them. The checks read the linked
  architecture, platform, minimum OS and selected SDK from each binary.
- `Preflight/SDK/shortcut.sh` briefly registers and removes one shortcut.
  `--self-test` routes a matching and a nonmatching ID within the local
  application target. It sends no operating system key presses.
  `--listen` shows a nonactivating prompt for at most 45 seconds.
  Press Control-Option-Shift-9 once during this window. A timeout fails
  the check and removes the registration. No general key monitor is used.
- `python3 Preflight/SDK/offline.py` requires both default routes to report
  unavailable before launching the synthetic test. It samples both routes
  during the run and checks them again at completion. Keep the Mac
  disconnected throughout. Sampling cannot rule out changes between checks
  and is not a packet trace. The runner never alters network settings.
