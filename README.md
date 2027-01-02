# SoundLens for macOS

SoundLens is a native menu bar recorder and searchable local transcript library. This branch provides a development build for Apple Silicon, macOS 26 or later. Runtime checks used macOS 27.4. Distribution signing, notarization and live acceptance are pending.

## Build and launch

Use Xcode with the macOS 26 or later SDK and Swift 6.2 or newer. The tested host uses Xcode 27.3. From the repository root run

```sh
git switch feat/soundlens-mvp
bash tools/app.sh release
open .build/SoundLens.app
```

SwiftPM fetches the pinned GRDB dependency. The bundle carries its MIT notice. The local ad hoc signature may change between builds, so macOS may recheck permissions. The app has no Python runtime dependency. For a temporary installation and an idle launch check use `bash tools/smoke.sh` with the app closed.

## Record and search

1. Open the recorder from the waveform menu. Choose English or Mandarin. Use **Library and settings → Settings and backups** to install the corresponding Apple speech assets if missing. Installation can require a network connection.
2. Record only authorized material. Choose Microphone or System audio and press **Record**. Approve only the intended macOS prompt. Check the meter. If access is denied, stop and review Privacy & Security in System Settings before a fresh start. A silent system tap cannot distinguish silence from a missing grant.
3. Select **Transcribe file** in the library for a local audio file. This path needs no microphone or playback. For an audible lecture, choose **Play and transcribe lecture** and authorize the scoped tap. Only this player supports automatic pause ownership. Meetings and other applications keep playing.
4. Use Control–Option plus R to show the recorder, N for a segment, T to enter or leave a personal thought, B to bookmark, P to pause or resume, and S to confirm stop. Change registrations in Settings. These shortcuts require the app to be running. For launch while quit use the macOS Shortcuts app's Open App action and assign an unused key.
5. Hiding the recorder leaves capture active. File transcription supports pause and resume. A replaced file ends the session as incomplete. A thought suspends the prior source and requires microphone access. The timeline shows the missed interval. Stop and wait for finalization before quitting. Restart never starts recording.
6. Select a session and a source row. Search spans sessions. The result includes time and a reference to the source. Filter the timeline for thoughts, marks or knowledge. Review the original before relying on a suggested edit.

## Privacy and portability

SoundLens stores its library and independent deletion ledger together in `~/Library/Application Support/SoundLens/`. Keep both. No key is needed. Temporary audio is removed after successful processing. After an interruption, inspect incomplete sessions and recover verified chunks in Settings within 24 hours. Recovery creates separate sessions and may duplicate text. Unsealed tails can be lost. Expiry is checked on launch and during idle maintenance while the app runs.

Keeping audio is opt-in for new recordings on the current launch. Playback and CAF export operate on a retained source. Back up archived audio separately. Export Markdown, text, JSON, SRT or WebVTT from the selected session. JSON preserves version and citation metadata. Caption formats contain timed original speech. The manual text backup is a ZIP containing a checksummed SQLite snapshot, capped at 128 MiB. Restore replaces the current library and can remove archived audio. Back up first. Local deletions replay on this Mac only. Backups and exports are unencrypted and remain separate copies. Deleting a session can preserve independent thoughts. This does not guarantee physical erasure.

## Optional intelligence

Use the sparkle button. Select a local loopback server or a trusted HTTPS endpoint with an OpenAI-compatible chat completions path and JSON output. API keys go to Keychain by exact endpoint. A local server may use an empty key. The preset uses [DeepSeek Flash](https://api-docs.deepseek.com/quick_start/pricing). Enabling, testing, sending a selected source, following a session and asking a question are separate actions. Testing uses synthetic text. Provider calls may cost money. Following a session can send multiple requests for existing and future finals. Personal thoughts require the separate toggle. Disable to stop and cancel. Text already sent cannot be recalled.

For analysis of a selected time range, choose a segment and enter seconds relative to session start. Only complete Apple finals inside both limits are eligible. The selection is frozen before confirmation and always excludes thoughts.

A suggested revision permits conservative punctuation and capitalization. Knowledge extracts and answers must quote their sources. Historical questions use up to six matching original texts from one selected session. Use short search terms. AI starts disabled on each launch. No auxiliary model or speaker recognition is enabled.

Select a saved original, revision or thought and choose **Save linked note**. Edit a note with **Revise note**. Earlier versions stay available in the unfiltered session, with only the newest revision in search.

The recorder offers compact, large-caption and focus modes. Its menu status
remains visible while the panel is hidden. In the workspace, **Speaker labels**
shows unknown identity separately from microphone or external audio.
Confirming a time range submits one authorized source per request. The
store publishes consecutive pairs together. A rejected second citation
rolls back that pair, leaving earlier committed results intact.

## Engineering checks

Use `bash App/package-check.sh` to build clean debug and optimized copies,
exercise each installed ZIP in a temporary library and check that modifying
a resource invalidates the developer signature. `bash App/final-local.sh`
runs the combined regression suite. These scripts require the local corpus.
The signed distribution and hardware gates remain open.


Python 3.12 is used only for verification. Close the app before running the launch exercises. From the repository root use

```sh
python3.12 tools/preflight.py --million
bash App/verify.sh
python3.12 App/fault.py
python3.12 App/local.py
python3.12 Tests/IntelligenceTests/provider.py
python3.12 App/loopback.py
python3.12 App/canary.py
python3.12 App/range.py
python3.12 App/scope.py --listing
python3.12 Benchmarks/corpus.py --download
bash App/exercise.sh
bash App/file-test.sh held-out
python3.12 tools/audit.py --matrix
python3.12 tools/gates.py --status
```

These checks use local fixtures, temporary Keychain items and loopback servers. The listing and public corpus download use the network. Neither microphone nor system audio is required for these commands. See [the delivery report](docs/engineering/DELIVERY.md), [coverage](docs/engineering/COVERAGE.md), [handoff](docs/engineering/HANDOFF.md), [experiments](docs/engineering/EXPERIMENTS.md), [specifications](docs/specifications/00_MASTER_SPEC.md) and the [licensed speech sample](Benchmarks/README.md). The release check `python3.12 tools/gates.py` intentionally exits nonzero while any mandatory gate remains open.
