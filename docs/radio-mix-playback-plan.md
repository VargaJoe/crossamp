# Story06 — radio-style continuous playback plan

Status: **implemented in source; acceptance qualification remains partial**.
Historical implementation branch: `feature/story06-gapless`, PR #7 to `develop`.
The agreed scope includes three selectable modes, including actual beat
synchronization. This document retains design history and broader acceptance
targets. [Playback transitions](playback-transitions.md) is the implementation
handoff. Physical music listening and broader performance qualification remain
pending; target numbers below are not measured results unless a dated receipt
says so. Longer playback stabilization remains deferred under [the roadmap's
accepted order](implementation-tasks.md#planning-order).

## User-visible outcome

Consecutive songs should sound like a radio mix: skip silence encoded at the edges and start the next song while the previous one fades out. For example, song A's five-second fade followed by two seconds of silence should overlap song B's audible opening instead of playing the full fade, silence, and B's opening silence in sequence.

Technical gapless remains the baseline in every mode. It must never become a paid-for-in-latency switch: turning mixing off must not restore Flutter-driven EOF progression or device reopening.

| Mode | Behavior |
|---|---|
| Original | Preserve decoded source content and authored transitions, using the existing continuous native source. No source-silence removal or crossfade. |
| Crossfade | Skip detected leading/trailing silence, then overlap the playable edges with gain ramps. |
| Beat-synced crossfade | Crossfade plus confident percussive beat alignment, local tempo matching and pitch-preserving time stretching. Fall back visibly to ordinary crossfade when confidence or preparation is insufficient. |

Default: **Crossfade, 5 seconds** when the preference is absent, including an existing installation's first use of the new version. Explicit saved choices always win. Startup still never autoplays. Users listening to continuous live/classical albums can select Original in one menu action. The accepted Hungarian names are Eredeti / Átkeverés / Ütemszinkronos átkeverés; the existing English application uses Original / Crossfade / Beat-synced crossfade.

The existing main-window context menu (`PlayerSession.openMenu`) now exposes `Transition between tracks` with three mutually exclusive checked choices and a `Transition length` submenu with Auto (sustained quiet ending) or manual 1, 2, 3, 5, 8 and 10 seconds. The [Auto contract](playback-transitions.md#auto-transition-timing) defines terminal-only level detection and its bounds. A title tooltip describes the mode, transition progress and any fallback. WSZ bitmap layouts remain unchanged. Main-window ownership and broadcast settings keep auxiliary windows consistent; preferences persist through restart. No DSP thresholds or decoder terms appear in this basic UI.

## Audible behavior and limits

- Edge detection is applied to decoded, resampled PCM before EQ/volume. Interior quiet passages are never trimmed. Original files are never changed.
- Initial detector defaults: 10 ms windows; a window is quiet only if the maximum absolute sample across **both** channels is below -60 dBFS; a removable edge run must last at least 150 ms. Keep a 20 ms boundary guard and use a short de-click ramp where a cut requires it. These conservative constants need listening calibration before acceptance; quiet musical material cannot be classified perfectly by amplitude alone.
- A fade is not the same as silence. Keep its audible content and overlap it with the successor. Crossfade uses the selected overlap length. Beat-synced crossfade additionally matches reliable local beat intervals using a bounded time warp and waveform-similarity overlap-add (WSOLA). Neither mode promises source separation, loudness normalization, harmonic matching, or semantic recognition of an authored fade, downbeat or phrase boundary.
- After edge trimming, overlap `min(requested, outgoing playable duration / 2, incoming playable duration / 2)`. This leaves room for successive transitions and guarantees no three-track overlap. At an integer-frame rounding boundary, prefer a shorter overlap. Extremely short clips use a de-clicked join, not a fabricated long fade.
- Start with complementary linear gains: `out = 1 - t`, `in = t`, `mix = out*A + in*B`. This avoids adding gain above the input peak bound for correlated full-scale sources. It can create a perceived loudness dip for unrelated or already-fading music: validate that explicitly by listening; do not silently switch to equal-power ramps without a clipping/headroom design. Existing EQ clipping behavior is a separate concern.
- An all-silent track can be skipped only when bounded decoding reaches EOF and confirms silence in a mixing mode. Bound traversal to at most one queue cycle, including repeat/shuffle; an all-silent queue ends with an explanatory status instead of spinning. Source silence exceeding retained lookahead reports a limitation rather than requiring unbounded analysis. Decode failure is still an error, never classified as silence.
- Apply leading trim when starting a track normally and on automatic/manual next/previous. An explicit seek honors the requested source position, even inside quiet material. The last track without a successor ends at its trimmed endpoint; no invented overlap or extra final fade.
- Position remains the position in the **original source**, and duration remains original duration. Skipping a two-second intro starts at about 0:02. During overlap native state tracks both source clocks; the bridge exposes both track identities, transition progress and the displayed track's source position. The main title/current-row changes once at the overlap midpoint; the incoming position is then already nonzero. This is intentional and testable, not a reset to a misleading 0:00.

## Native design

Keep the existing Rust owner thread, native queue selection, continuous 48 kHz stereo output, generation cancellation and post-mix EQ/analyzer chain. Flutter sends preferences and renders snapshots; it never schedules an audible boundary.

The original single-track `Chunk` model has been extended with both transition participants and source-time mappings. Mixed PCM cannot be represented safely by merely relabeling an outgoing chunk: native ownership and queue invalidation account for both audible participants.

1. Typed transition configuration and a validated bridge setter expose mode plus overlap duration. `PlayerController` persists settings in its JSON state and restores them before preparing playback; generated FRB bindings carry the contract. Preferences and state revisions remain separate from source position.
2. Implementation refinement: reuse the playback decoder with bounded rolling outgoing-tail and incoming-head PCM instead of a separate full-file analysis pass/cache. Quiet windows at the source edges are detected while filling lookahead; a trailing run is removed only once decoder EOF proves it is at the edge. Interior quiet PCM is preserved. A quiet tail longer than retained lookahead gets an explicit limitation notice instead of speculative interior trimming. There is no persistent analysis cache to invalidate.
3. Decode the first audible prefix within a bounded startup preparation budget (initial target 200 ms additional work on local fixtures); if exhausted, start available content and report a degraded state. Blocking filesystem calls themselves are not a hard real-time guarantee. Limit PCM lookahead to 20 seconds, with only enough outgoing tail for the chosen overlap; reuse the same worker and check cancellation between decode blocks and DSP steps. Normalized source clocks remain independent of output time during stretching.
4. The worker overlap planner retains bounded unmixed source windows, attaches both source spans and generation/revision to prepared mixed packets, and releases transition buffers after cancellation/completion. Buffer and packet caps are independent of file length; no third track is audible. The original 16 MiB extra-PCM target is a qualification target, not a measured process-private-memory claim. Device callbacks consume prepared PCM and perform no file access or analysis. See the canonical handoff and implementation constants for current bounds, including beat-synchronization scratch work.
5. A transition becomes committed when its first mixed frame is consumed, not when prepared. The snapshot includes phase (`idle`, `preparing`, `overlapping`, `fallback`), outgoing/incoming identity, the displayed track's original-source position, progress and fallback reason. Halfway title handover and end-of-overlap ownership happen in native sample time. UI polling observes them.
6. If analysis or successor preparation misses the mixing deadline, keep current audio moving and use the existing technical gapless path where data is ready. Do not wait for analysis or replay consumed audio. Report `Radio mix unavailable for this transition` with a concise reason. A preparation/decode error retains existing visible error semantics. Unknown-duration or slow files are not promised a successful mix without evidence; the supported local acceptance fixtures must not fall back.

Measure rolling preparation and DSP against Original mode on the same files; do not assume its I/O/CPU cost is free. Account for all live PCM, including active output and pending transitions, rather than only the DSP scratch space. Do not enlarge buffers without bounds or hide fallback rates to make tests pass.

## Commands, queue edits and races

| Event | Required behavior |
|---|---|
| Pause/resume | Freeze/resume both source clocks and ramp progress together. |
| Stop/load | Cancel both sources, analysis and prepared generations; no delayed restart. |
| Seek | Cancel overlap, seek the displayed/current track to the requested original-source position, then replan its next boundary. |
| Explicit next/previous/double-click | Cancel overlap and act relative to the displayed/current queue entry using existing native navigation semantics. Manual transport remains immediate; v1 does not add a several-second manual-transition delay. |
| Edit/reorder/change shuffle or repeat before overlap starts | Invalidate prepared successor and replan without changing consumed current audio. |
| Edit after overlap starts | Freeze the two committed participants through this overlap; apply new queue/modes to selection after it. Removing either audible participant stops playback, consistently with current-track removal, and cancels both. Never continue a removed audible track silently. |
| Change mix mode/duration | Apply at the next uncommitted transition; finish an already audible ramp smoothly. A seek/stop still takes effect immediately. |
| Queue exhausted | End current track naturally at the appropriate mode's endpoint. |

Track each playback **occurrence** with a distinct native Track identity: a
one-item repeat overlaps two instances with independent clocks and must never
introduce a third audible instance. The original transition slice deduplicated
paths and rejected duplicate native keys. The later [playlist-document
milestone](playlist-formats.md) preserves repeated source entries with unique
occurrence IDs; direct file/folder additions still deduplicate sources.

### Beat synchronization

The additional mode uses stereo energy-onset analysis of bounded transition windows, requires several consistent beats, and follows measured local intervals rather than a single whole-song BPM. A monotone source-time map aligns trusted beat pairs and returns toward normal playback speed. WSOLA copies locally similar waveform grains at original sample spacing, preserving pitch while changing timing; it is not playback-rate resampling. Rate/phase/confidence limits deliberately fall back to Crossfade, with a user-facing explanation. Very short overlaps may not contain enough beats to synchronize.

Independent tests must measure the rendered incoming pulses against known outgoing beat times, not merely compare planner metadata with itself. Test changing tempo, stationary and beating tones, stereo phase cancellation, pitch at faster/slower rates, end-of-stretch continuity, and cancellation. The implementation does not infer musical downbeats, 8/16-bar phrases or harmonic compatibility; those would need additional evidence and algorithms.

Algorithm background: [WSOLA, Roelands and Verhelst](https://www.isca-archive.org/eurospeech_1993/roelands93_eurospeech.html); [time-scale modification review, Driedger and Müller](https://www.audiolabs-erlangen.com/content/05_fau/professor/00_mueller/06_projects/90_siamus/2016_DriedgerMueller_TSMOverview_AppliedSciences_ePrint.pdf).

## Implementation checkpoints and remaining acceptance

Checkpoints 1–3 are implemented with the rolling-analysis adjustment above and the later beat-synchronization mode. Current numerical gate results are recorded in the [playback transitions handoff](playback-transitions.md). Checkpoint 4 remains partial: consult [playback transitions](playback-transitions.md) for current Release evidence; physical music listening and the broader performance matrix below remain pending. The sequence records the intended review/evidence separation, not unimplemented product controls.

1. **Native contract and analysis prototype:** configuration/state types, playback occurrence identity, edge detector with fixtures and cancellable bounded rolling analysis. No full-file analysis cache is used. Keep measured startup/I/O/CPU results separate from broader targets.
2. **Audible native transition:** bounded two-source PCM mixing, exact source clock handover, all transport/queue invalidation semantics, deterministic rendered-output tests. Preserve the existing Original-mode gapless tests. Commit the working native slice.
3. **Product controls:** generated bridge, controller persistence/migration, menu and cross-window state, source-time display and fallback explanation. Test missing/corrupt settings and native errors. Commit the usable Windows feature.
4. **Release validation and handoff:** real device smoke, rendered-output evidence, listening, six-skin/panel regressions and controlled performance comparison. Update Story06/roadmap, PR scope and merge recommendation only from those results. Commit final evidence; the maintainer merges manually.

Named EQ presets remained separate from this transition slice and were completed in the later foundation-completion change. Android, streaming and other platform validation are outside this Windows feature slice.

## Acceptance evidence

The previous zero-player-added-samples measurement proves only the technical baseline. New acceptance must compare the actual rendered PCM against content-aware expectations:

| Fixture / scenario | Required evidence |
|---|---|
| A with 5 s fade + 2 s trailing silence; B with 2 s leading silence | At default settings, B's audible opening overlaps A's playable tail for the calculated interval; source edge silence is absent except the documented guard; both sources are present in the mix. |
| Known decoded frame counts, including mixed sample rates and mono/stereo | Output length equals sum of trimmed playable frame counts minus planned overlap; reference gains/source offsets match rendered samples within float tolerance. |
| Nonzero low-level tails, music in one stereo channel, quiet intro, interior pause | No trim based on the other silent channel; internal pauses retained; detector decisions documented and listening checked. |
| Unrelated signals, identical/in-phase and antiphase full-scale signals | Mixer never exceeds the input peak bound before EQ; gain ramps are continuous. Document possible phase cancellation and loudness dips instead of calling the mix perceptually perfect. |
| Short, silent, one-track-repeat, repeated-source and 100 tiny-track queues | No negative overlap, three-way mix, busy loop, runaway memory or occurrence identity confusion; duplicate native queue keys are rejected explicitly. |
| Queue changes, pause/seek/stop/removal at beginning/midpoint/end of overlap | Exact state/clock rules above, no stale audio revival or late snapshot rollback. |
| Original mode | Existing PCM reference and zero inserted-gap fixtures unchanged; source silence preserved. |
| Slow/failed analysis, modified/deleted files, unknown duration | Bounded cancellation/memory, explicit fallback/error, no analysis-induced audio waiting. |
| WAV/FLAC/MP3/OGG | Exercise real decoded boundaries. Separate decoder padding from authored silence and report codec-specific limitations; no blanket sample-perfect codec claim. |

The dedicated radio-mix smoke entry point/script uses the existing temporary-Release-and-restore workflow. It covers the real bridge, menu choice/persistence, native overlap telemetry, source-time title handover, pause/seek/stop, auxiliary commands and post-mix spectrum. Native numerical tests separately cover PCM, queue/transport behavior and beat synchronization; telemetry alone cannot prove an audible overlap. The test entry point stays outside the normal executable. Passing current Release results are recorded only in the canonical handoff after each run completes.

Run the regression commands and the implemented transition smoke:

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
.\tests\run-radio-mix-smoke.ps1
```

Broader performance protocol still pending: paired Original/Crossfade/Beat-synced runs of the same long and short local files on the same host, with cold/warm filesystem state and spectrum on/off. There is no analysis cache to warm. Record time to first audio, CPU, private bytes, underruns, fallback count and cancel/shutdown latency. Initial targets: no underruns/unexpected fallback in suitable local acceptance fixtures; extra startup work <=200 ms; extra transition PCM <=16 MiB; no growing memory across 100 transitions; existing Release shutdown/visualizer guards remain satisfied. The current radio Release harness samples per-mode CPU/private bytes on the same short percussive fixtures; those results do not establish this broader matrix. Report the mix/analysis CPU cost separately. The previous 1.0113% visualizer delta did **not** establish the historical <1% target or CPU non-regression and must not be reused as proof for this feature.

Manual sign-off: listen to an authored fade-to-silence pair, a hard-ending pair, a quiet intro and a continuous live album in Original mode. Check for dead air, clipped attacks, abrupt cuts, pumping and excessive dips at 1/5/10 seconds. If the chosen ramps/detector fail this, tune and repeat the content tests before claiming the radio feature complete. No physical-output claim follows from muted automation alone.

## Code map and related documents

- `native/audio_engine/src/gapless.rs`: continuous source, queue/generation rules and overlap clocks.
- `native/audio_engine/src/mix_stream.rs`, `transition_dsp.rs`: bounded rolling analysis/mixing, beat alignment and pitch-preserving time stretching.
- `native/audio_engine/src/player.rs`, `native/audio_engine/src/api/player.rs`: native configuration, commands, snapshots and shared output chain.
- `lib/services/player_controller.dart`: backend facade, commands, JSON persistence and snapshot adoption.
- `lib/services/player_session.dart`: menu, main-window ownership and auxiliary-window synchronization.
- `tool/radio_mix_smoke.dart`, `tests/run-radio-mix-smoke.ps1`: transition Release harness using the established restore workflow.

See [playback transitions](playback-transitions.md), [technical gapless evidence](gapless-playback.md), [Story06](stories/story06-gapless-playback-equalizer.md) and [roadmap](implementation-tasks.md). PR #7 contains the implemented transition modes; implementation remains distinct from pending physical listening and broader performance acceptance. Story06 stays Partial for those validation items; named EQ presets were completed later.
