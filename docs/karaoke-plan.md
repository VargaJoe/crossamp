# CrossAmp karaoke extension plan

Status: **K1–K4 implemented for development trials**. See
[K1 implementation and acceptance](karaoke-k1.md), [K2 practice](karaoke-k2.md)
[K3 recording and hardware qualification](karaoke-k3.md) and
[K4 preparation and playback](karaoke-k4.md). The original plan was
prepared on 2026-10-31 against `3e252cdba59a5dbb28cb7054a7d9cdc366854dbf` for planning.
Joe later authorized K1 Windows/Android execution independently of seek PR33 acceptance.

Owner update 2026-11-01: PR33 was merged to develop and integrated into the K1
branch. Joe explicitly authorized the optional LRCLIB adapter described below;
its search, preview and local LRC acceptance now belong to this K1 follow-up.
See [current behavior](karaoke-k1.md#lrclib-search-and-download).
Owner update 2026-11-03 supersedes the original per-track **Start karaoke**
workflow below: an open stage follows ordinary main playback automatically on
both platforms. See [the automatic-stage contract](karaoke-stage-follow-2026-11-03.md).
The order below is a proposal, not a change to the accepted product roadmap.

## Product goal and first usable release

Turn CrossAmp into an offline karaoke player while keeping its classic player,
playlist, EQ, existing media library and single native audio owner. The new UI
uses English labels and CrossAmp's own design language. Imported `.wsz` assets
retain their original graphics; karaoke gets its own readable auxiliary surface.
Ship it as an optional built-in module activated from the menu; a general
third-party plugin runtime is not required for the karaoke feature.

The first deliverable is **local music + imported timed lyrics + a synchronized
stage screen**, on Windows and Android. A microphone, AI model, account or server
is not needed for that release. An existing instrumental backing track works;
ordinary songs also work for sing-along with their original vocals still present.

Later milestones add practice tools, microphone mixing/recording, and preparation
of karaoke versions from ordinary songs. Creating an instrumental, obtaining the
lyrics, aligning the lyrics, and evaluating a singer are separate capabilities.

## Verified starting point

| Existing capability | Integration consequence |
|---|---|
| Rust/Rodio/CPAL output, local decoding, music EQ and real-PCM visualization | Reuse the owner and output. Do not launch a second player for karaoke. |
| `Playback.positionMs`, duration, status and queue occurrence IDs | Good integration points, but the current 250 ms Dart poll is not a precise presentation clock. |
| Original, crossfade and beat-synced transitions, including edge-silence trimming | Karaoke needs an explicit source-time policy; ordinary crossfades can expose two songs at once. |
| `PlayerSession` desktop auxiliary windows and Android shared session | Add an operator view/stage view without independent audio ownership. |
| Android SAF imports and app-private copies | Import lyrics and future packages through real document access, not fabricated filesystem paths. |
| Library identity, queue-occurrence identity and explicit device-link transfers | Keep song assets separate from queue occurrences. Karaoke-package transfer is a later explicit capability. |
| No lyrics parser, karaoke model, microphone capture or general key/tempo control found | These are new work. Existing transition WSOLA is not a finished general practice DSP. |

Relevant baselines: [architecture](architecture.md),
[transitions](playback-transitions.md), [media library](media-library.md),
[system controls](system-controls.md), and [device link](device-link.md).
Historical proof in those documents is not karaoke acceptance.

## User workflow and surfaces

1. Select a local track in the existing playlist or media library. Open
   **Player menu → Karaoke** and choose **Import lyrics…** or an existing lyric
   association. Importing and previewing do not start playback.
2. Preview the title, duration, lyric timing and first lines. A missing or
   mismatched lyric file leaves the track playable and offers correction.
3. Select **Start karaoke**. This is an explicit transport action. When entering
   from normal playback, the owner pauses, resolves the displayed queue occurrence,
   cancels any overlap/preparation and preserves its original source position
   before starting under the karaoke policy. An error leaves playback paused.
4. The stage displays the previous/current/next lyric lines, current-line emphasis,
   title, an instrumental-break indicator and the next song. Only real word timings
   may produce word highlighting. Plain text remains an untimed lyric sheet.
5. **Lyrics earlier / Lyrics later**, a signed millisecond value and **Reset**
   correct timing. Positive UI delay means the text appears later. The proposed
   range is ±10 seconds in 50 ms steps, with keyboard and touch operation.
6. Stop/Next/Previous/seek and media keys still use the shared player commands.
   Exiting karaoke removes its session overrides. It never starts a microphone or
   restores playback automatically after restart.

| Surface | Behavior |
|---|---|
| Windows operator view | Playlist, lyrics import/correction and later practice/microphone controls alongside the classic player. |
| Windows stage window | Resizable auxiliary window, optional fullscreen on a selected monitor. HDMI-connected TVs act as displays. Monitor removal returns the window to an available screen. |
| Android | Foreground karaoke page plus landscape-capable fullscreen. System Back leaves fullscreen, then returns to the player. Touch targets and text respect accessibility settings. |
| Stage appearance | Large adjustable text, high contrast, visible focus and a neutral/static background in K1. A later visualization background must reuse one active renderer surface; the lyric layer stays readable. |

Karaoke keeps the existing queue and normal next/repeat behavior, using Original
transitions throughout its session. Party requests, a separate singer queue,
smart-TV installation, casting and a phone-as-wireless-microphone are later scope.

## Four delivery milestones

| Milestone | Usable result | Windows | Android | Relative effort |
|---|---|---|---|---|
| **K1 — Offline lyrics and stage** | Local audio, LRC import, source-time synchronization, offset correction, karaoke policy, fullscreen | Operator and separate stage window | Shared fullscreen/page | Medium |
| **K2 — Practice tools** | Line timing editor, A–B practice, independent pitch/tempo, optional imported word timing | Full feature | Full feature | Medium–large |
| **K3 — Microphone and recording** | One mic, input meter/gain, optional monitoring/effects, dry/mixed recording | Qualified wired/USB paths | Runtime permission and qualified foreground input paths | Large; hardware-sensitive |
| **K4 — Assisted karaoke preparation** | Instrumental/guide stems, draft lyric alignment, correction, portable karaoke package | Local preparation worker and package player | Package import/player; on-device AI is separate research | Large; model-dependent |

Deliver K1 → K2 → K3 as product increments. K4 depends on K1 and K2 and can be
scheduled before K3 if automatic preparation becomes the priority. Each milestone
needs its own reviewable change and both platform builds. Mic and AI dependency
spikes belong to their milestone, not a separate broad stabilization project.
Calendar estimates should follow the K1 clock prototype and K3 hardware probe.

### K1 acceptance

- Import a user-selected UTF-8/BOM LRC with line timestamps, metadata, multiple
  timestamps per line and a file offset. Normalize once; document the imported
  offset convention with interoperability fixtures. Preserve the original text.
- Treat duplicate timestamps deterministically, retain simultaneous lines, sort
  valid cues stably, and report malformed entries. Bound imports to 1 MiB,
  10,000 cues and 16 KiB per line; render text, never HTML or executable content.
- Provide instrument breaks, empty-file/plain-text states, offset reset, per-song
  persistence and complete offline restart. Two queue occurrences of the same
  recording share lyric assets while keeping their own playback identity.
- On generated reference fixtures, target **≤100 ms p95 presentation error**
  against the normalized source clock after calibration, without accumulating
  drift over 20 minutes. This is a design target, not an existing measurement.
- Pause freezes cues. Seek, replay, Stop/Next, track removal, repeat and failed
  loading discard old timing generations. Pending transitions cannot restart.
- Show correct cues on both platform runtimes. Windows second-monitor/fullscreen
  and Android Back/recreation require physical/manual acceptance in addition to
  automated tests. No changes to user media or the frozen public beta.

### K2 acceptance

See the [K2 implementation and test guide](karaoke-k2.md) and
[enhanced LRC dialect](karaoke-word-timing.md).

- Add line insertion, text correction and tap-to-stamp timing, plus explicit
  export to a new LRC. Saving never silently rewrites a source song or lyric file.
- A–B practice uses original source times and reanchors on each loop. No old
  words, audio tail or metronome-like drift may carry across a loop boundary.
- Initial proposed controls: tempo **75–125%**, key **−6…+6 semitones**, separate
  reset buttons. Changing key retains tempo; changing tempo retains pitch.
- Render imported word timing only when genuine ordered word intervals exist.
  Enhanced-LRC support needs a documented tested dialect; ordinary LRC remains
  line-based. Manual timing is always available without inference.
- Validate music/guide alignment, source-time mapping, seek/loop, output duration,
  DSP latency compensation, sample-rate changes and artifact quality at the
  control extremes. Settings affect the music/guide, not the live microphone.
- Evaluate [Signalsmith Stretch](https://github.com/Signalsmith-Audio/signalsmith-stretch)
  as the preferred initial DSP candidate: its C++ pitch/time API and reported
  latency need a small Rust C-ABI adapter and Windows/Android build/runtime proof.
  Pin its revision and notices before adoption; existing transition DSP is a
  comparison candidate, not an assumed drop-in replacement.
- Prepare stretched/pitch-shifted blocks on a bounded cancellable worker. Carry
  source-time maps with the blocks; the output callback consumes prepared audio
  and does not perform heavyweight analysis or unpredictable FFT work.

### K3 acceptance

- Select one input device, explicitly enable **Microphone**, display an input
  meter and independently control music/mic gain. Denial or disconnection leaves
  normal music playback available; no automatic switch to a different input.
- Monitoring starts off. A recorded vocal may be captured without routing it to
  speakers. Effects start dry; bounded echo/reverb and a final peak limiter are
  available after basic capture/mixing is proven. Feedback cancellation is not a
  promised effect. Muting/closing the mic also clears effect tails.
- Windows needs actual input IDs and same-owner stream lifecycle. Android needs
  just-in-time `RECORD_AUDIO`, input-route handling, a visible active state and
  permission-revocation behavior. Capture/recording stops on backgrounding, loss
  of audio focus or leaving the last karaoke control surface; ordinary playback
  follows existing lifecycle rules. Background mic capture is outside K3.
- Compare shared CPAL input with a native Android capture adapter feeding bounded
  JNI input buffers. Prefer the shared path if it meets real device/lifecycle
  requirements; select the Android-specific path if measurements justify it.
  Both alternatives retain the existing single playback output.
- Adapt independent input/output clocks with bounded buffers and resampling.
  Capture callbacks perform no disk I/O, bridge calls, model work or allocation.
  Device changes cancel stale callbacks and require an explicit mic restart.
- Proposed live-monitoring qualification target: **≤30 ms p95 measured round-trip
  latency on a named wired/USB configuration**, alongside clean listening and
  underrun checks. This is a hardware acceptance target, not an Android-wide
  guarantee. Slower paths can still support recording or hardware direct
  monitoring; Bluetooth live monitoring remains unqualified.
- Explicit **Record** saves dry mic and/or mixed WAV through bounded writer queues.
  Record gain is independent of the monitor switch and speaker master volume.
  Pause pauses transport and recording timelines; seek/Next ends the current
  take, then transport proceeds without automatically starting another take.
  Key/tempo changes end the take before applying. Store source start, key/tempo,
  frame counts and input compensation with the take. Effects are reset at take
  boundaries. Mark dropouts/incomplete takes honestly. Stop also disables input.
- Finalize files atomically in app storage; export on request. Handle disk full,
  writer failure and interrupted `.part` files with an explicit recover/discard
  choice. Initial limits: two hours or 2 GiB per file, whichever comes first.
- Real microphone, audible mix, unplug/focus behavior, latency and recording
  alignment must pass on Windows and a physical Android device. Emulator or
  fake-backend evidence cannot qualify live singing.

### K4 acceptance

1. **Create karaoke version…** accepts a chosen local recording and starts a
   cancellable Windows worker. Maximum initial source length: 30 minutes;
   concurrency: one preparation job. Progress and disk/resource limits are visible.
2. Model download is an explicit separate action. Pin code/model versions,
   checksums and permissions for distribution. Once installed, preparation runs
   locally; songs and microphone audio are not uploaded.
3. Produce a backing stem and optional guide-vocal stem on exactly the same
   source timeline and sample grid. Preserve start padding and common gain
   relationships. The guide slider exists only for a real vocal stem.
4. Import supplied lyrics first. Optional local transcription produces an
   **editable draft**, followed by alignment and a timing preview. Singing,
   backing vocals, language changes and long instrumentals need correction.
   Low-confidence/missing text must not become invented certainty.
5. Let the user approve/correct the preparation, then save a versioned portable
   package. Cancellation/failure removes only that job's staged derivatives;
   it never overwrites the original recording or an accepted package.
6. Import and play the package offline on both platforms. Android does not depend
   on a running PC. Its first K4 release consumes prepared packages; local Android
   separation/transcription is a distinct later performance/packaging decision.

K4 uses an experimental stereo center estimator and supports manually supplied
stems. A learned separation model remains **unselected**. Demucs is a useful prototype
reference, but its original repository is archived and its author's current
fork explicitly distinguishes the MIT code from uncertain model-weight rights.
Do not assume those weights can be bundled. Select an exact model only after
quality, CPU/GPU cost, cancellation, provenance and redistribution checks.
See the [original repository](https://github.com/facebookresearch/demucs) and
[author's model-license statement](https://github.com/adefossez/demucs#license).
If no suitable distributable model is established, ship package import/playback
and manual preparation while keeping automated generation visibly experimental.

Optional online lyric search is an independent, user-triggered adapter. A
candidate is [LRCLIB](https://lrclib.net/docs); verify current API/data conditions
before adoption. Show the selected recording/version, provenance and duration
match. A title match does not establish timing correctness. Provider lookup is
not a prerequisite for K1–K3 or for offline playback of accepted packages.

## Playback, synchronization and audio ownership

```mermaid
flowchart LR
    UI[Operator and stage views] --> SESSION[PlayerSession command lane]
    SESSION --> OWNER[Single Rust audio owner]
    OWNER --> CLOCK[Generation-bound source clock]
    CLOCK --> LYRICS[Lyric renderer]
    MUSIC[Audio or aligned backing and guide stems] --> DSP[Practice DSP and music EQ]
    DSP --> MIX[Monitor mix and peak limiter]
    MIC[Explicit foreground mic input] --> FX[Mic gain and effects]
    FX --> MIX
    MIX --> TAP[Bounded PCM visualization tap]
    TAP --> MASTER[Master gain and one output]
    DSP --> REC[Recording mix and limiter with bounded writer]
    FX --> REC
    WORKER[Optional offline preparation worker] --> ASSETS[Validated song assets]
    ASSETS --> MUSIC
```

All transport, input activation and configuration changes pass through the
serialized controller/session lane. Secondary Flutter windows only display
state and issue commands. Native callbacks consume prepared bounded data.
Separate capture and file-writing workers do not create another playback owner.

While karaoke is active, apply an **effective session override** of Original:
no crossfade, beat correction or edge trimming. Do not overwrite the saved normal
transition preference, and do not restore a stale preference over a newer edit.
The transition UI explains the effective policy. Leaving the session removes
the override; pending jobs/generations cannot reapply it later.

Lyrics are indexed by original recording time, not by decoder prefetch, output
sample count alone or elapsed wall-clock time. Introduce a lightweight timeline
anchor containing queue occurrence, recording identity, generation, status,
source position, effective rate and uncertainty/latency information. Seek, load,
Stop, loop, tempo change and resume invalidate/reanchor it. A song association
must also identify the underlying recording, never just title or queue index.

The present 250 ms poll remains the ordinary player baseline. Prototype a small
active-only timeline feed (initial budget 20 Hz) and local monotonic interpolation
for karaoke. Map native/Dart clock domains explicitly; do not subtract unrelated
monotonic epochs. Freeze on pause/stall and stop extrapolation after a missing
anchor for 250 ms, showing a waiting state rather than drifting onward. The
request/publication path must not wait for a Dart call inside an audio callback.
Multiple stage surfaces share the owner's anchors instead of multiplying polls.

Separate **per-song lyric correction** from **per-output/session display delay**.
Normalize file offsets once. Calibrate the audible/display relationship after
output or DSP changes; a source-position snapshot is not proof of speaker timing.
Do not apply mic input compensation to lyric timestamps. K2 must carry the
source↔output mapping through stretch latency, seek pre-roll and tail flush.

K3 keeps music EQ on the music branch. Mic effects use a separate branch. Mixed
output uses a peak limiter, the real-PCM visualization tap and existing master
gain. The recorder taps its documented pre-master bus so reducing speaker volume
does not erase the take. With karaoke disabled the normal chain is bypassed
without altering its gain, ownership or lifetime.

## Storage, identity and portability

- Proposed app-private layout: `karaoke/index.json`, `karaoke/songs/<id>.json`,
  imported lyric assets, staged preparation jobs and recordings. Use schema
  versions and atomic writes independently of `player.json` and `library.json`.
- A song record contains an asset UUID, exact recording fingerprint, duration,
  library reference when present, normalized lyric cues, optional word intervals,
  provenance, lyric offset, practice preferences and optional stem descriptors.
  Content hashing happens in a bounded worker on explicit association/preparation.
- Queue occurrence IDs identify active instances, not permanent lyric ownership.
  A rename/relink can retain a verified recording association. A content/tag edit
  that changes the byte fingerprint needs verification or explicit re-association;
  duration/title similarity alone never silently accepts a different performance.
- Android imports through SAF into bounded private assets. Revocation does not
  corrupt accepted copies; stale work cannot attach itself after Stop/Next.
  Explicit export uses the platform destination chooser. No scanner writes lyrics
  or generated audio back into the user's collection.
- K4 package proposal: `.crossamp-karaoke.zip`, a data-only `manifest.json`,
  normalized lyrics, backing audio, optional guide stem and their SHA-256 hashes,
  frame counts and sample rate. Include version/provenance; exclude local absolute
  paths and machine-specific library/queue IDs. Imported assets get local IDs.
- Validate package paths, asset allowlist, hashes, cue bounds and audio lengths
  before committing. Initial limits: 64 entries and 2 GiB uncompressed; reject
  traversal, symlinks, nested archives and unsupported future schemas. A package
  cannot run scripts, load a native plugin or fetch arbitrary URLs.
- Device Link does not automatically acquire karaoke-package/recording access.
  An eventual transfer operation needs explicit selection, size/hash verification
  and the existing receiver commit rules. Remote approval never enables a mic.

## Implementation map

Paths marked new are proposals, not existing features.

| Area | Existing integration | Proposed addition |
|---|---|---|
| Domain and persistence | `lib/services/media_library.dart`, `player_controller.dart` | New `lib/services/karaoke/` models, LRC import, repository, timeline and session policy |
| UI/window lifecycle | `lib/services/player_session.dart`, `lib/ui/main_window.dart`, `lib/ui/mobile/` | New `lib/ui/karaoke/` operator/stage/editor views and `karaoke` auxiliary kind |
| Clock and native DSP | `native/audio_engine/src/api/player.rs`, `player.rs`, `gapless.rs`, `transition_dsp.rs` | New native timeline/practice DSP modules, generated bridge update and generation checks |
| Android import/input | `AndroidFileAccess.kt`, `AndroidLibraryAccess.kt`, `AndroidRuntime` and manifest | New explicit input/lifecycle adapter and later runtime microphone permission |
| Capture/mix/record | Single native output owner and bounded visualization paths | New input buffering/resampling, mic effects, separate recording bus/writer |
| AI preparation | `native/ai_engine/` is presently a stub | Dedicated pinned worker protocol/package; no inference in Flutter UI or device callbacks |

## Verification and release boundaries

Use generated tones/clicks/lyrics, owned vocal recordings and appropriately
licensed sample material. Keep personal songs out of automated test artifacts.
Do not claim new acceptance from historical tests or a mocked AudioBackend.

| Layer | Required evidence |
|---|---|
| Parser/storage | Malformed/oversized inputs, Unicode, offset conventions, simultaneous cues, migrations, atomic failure/restart, identity/relink and Android access denial |
| Timeline | Native source-frame fixtures plus actual Flutter rendering, two queue occurrences, drift, pause/stall/seek/loop, generation races and output calibration |
| Audio | Actual decoded PCM, same owner, normal playback regression, key/tempo measurements, aligned stems, microphone resampling, limiter and recording contents |
| Platforms | Windows release build/runtime and Android ARM64 build/runtime for every milestone; physical input/output acceptance where the feature depends on hardware |
| Import/export | Valid portable round-trip, unknown schema, tampering, extraction bounds, disk full, cancellation and original-file hashes unchanged |
| Manual product gate | Complete workflow using the packaged candidate; listening/latency and secondary-display claims require named physical-device receipts |

Implementation-time baseline commands from the workspace root:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1
cargo test --manifest-path native/Cargo.toml --workspace
flutter build windows --release
flutter build apk --debug --target-platform android-arm64
```

Resolve the toolchain with PATH or explicit parameters. Run meaningful focused
checks during development, then applicable normal regression/platform checks.
Build/sign/install recipes must preserve existing profiles, application identity,
signing and version upgrade rules. A debug APK is not a production release.

Short owner smoke for each packaged milestone:

1. Import disposable music and lyrics; preview before Play and correct timing.
2. Pause, seek backward/forward, Stop, repeat and Next; observe the matching text.
3. Windows: move/fullscreen the stage on the second screen. Android: fullscreen,
   Back, background/foreground and restore without duplicate playback.
4. K2: change key/tempo and A–B loop; listen and watch timing together.
5. K3: explicitly enable input/record, adjust levels, disconnect/revoke input and
   replay the saved take; confirm clean shutdown and no lingering capture.
6. K4: prepare/cancel/import a package, switch guide level and play it offline on
   Android; original files and normal player preferences remain intact.

Before implementation, audit the then-current branch/PR chain and existing manual
acceptance work; this plan does not choose the dirty current branch as its base.
Keep milestone changes reviewable, with independent review where authorized.
Merge, publishing and physical acceptance remain owner decisions.

## Later options and unresolved decisions

- CD+G/MP3+G, MIDI/KAR and karaoke video need explicit format/rendering milestones.
  They are not covered by an audio+LRC release.
- Singer scoring needs reference pitches, voiced-region detection and measured
  input alignment; accurate lyric display alone cannot provide a fair score.
- Duets/two mics, requests/party queue, casting, standalone smart-TV apps and
  network-phone microphones need separate designs and platform evidence.
- K1 clock-feed design and output calibration are prototype gates. K2's exact DSP
  revision, K3's qualified microphone/output devices, and K4's exact model/runtime
  remain implementation choices requiring measured evidence.
- Recommended next implementation slice: **K1 end to end on both platforms**,
  including the actual clock/transition policy and one usable offline workflow.

### Priority triage — 2026-10-31

Before starting K1, investigate the owner's reported **CA-MAN-001** short audible
congestion after seeking on Android. It is a reported symptom, not an independently
reproduced product defect; the source format and frequency are still unknown.
A bounded reproduction/fix slice is proposed because seeking and A–B practice
depend on the same transport. Use disposable local fixtures, compare Windows and
Android, and retain an explicit physical-phone retest if unavailable. Failure to
reproduce is an open result, not proof of repair or a reason for indefinite work.

The initial priority check found PRs #25–31 open/unmerged. The owner subsequently
authorized one-feature-per-commit squash integration, which completed at
`4c0e6619776d2846c088f8d091055c772f95a0c9` with the original reviewed tree intact.
See [the integration handoff](merge-handoff-2026-10-31.md). The next authorized task
is the focused seek investigation/fix from clean merged develop on a separate
branch. Device Link pairing/transfer and UX findings have their own follow-up;
they are not dependencies of offline K1. Karaoke remained proposed at that
priority checkpoint. Joe subsequently authorized K1 on a separate branch while
seek PR33 physical acceptance stayed pending; see [the K1 handoff](karaoke-k1.md).
The seek work remains a bounded slice rather than a broad stabilization milestone.

Technical references: [Android audio latency](https://developer.android.com/ndk/guides/audio/audio-latency),
[Android recording permissions/lifecycle](https://developer.android.com/media/platform/mediarecorder),
[Signalsmith pitch/time and latency](https://github.com/Signalsmith-Audio/signalsmith-stretch),
[LRCLIB API](https://lrclib.net/docs), and the Demucs references above.
