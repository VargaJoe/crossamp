# Story06 — radio-style continuous playback plan

Status: **planned, not implemented**. Continues on `feature/story06-gapless`, PR #7 targeting `develop`. Joe confirmed that the technical gapless fix stays, but it does not satisfy the requested continuous-listening feature. This document is the implementation contract for that remaining work; tuning values below are proposed defaults, not measured results.

## User-visible outcome

Consecutive songs should sound like a radio mix: skip silence encoded at the edges and start the next song while the previous one fades out. For example, song A's five-second fade followed by two seconds of silence should overlap song B's audible opening instead of playing the full fade, silence, and B's opening silence in sequence.

Technical gapless remains the baseline in every mode. It must never become a paid-for-in-latency switch: turning mixing off must not restore Flutter-driven EOF progression or device reopening.

| Mode | Behavior |
|---|---|
| Original / Album | Preserve decoded source content and authored transitions, using the existing continuous native source. No source-silence removal or crossfade. |
| Radio mix | Skip detected leading/trailing silence, then overlap the playable edges with gain ramps. |

Proposed default: **Radio mix, 5 seconds** when the preference is absent, including an existing installation's first use of the new version. Explicit saved choices always win. Startup still never autoplays. Users listening to continuous live/classical albums can select Original / Album in one menu action.

Use the existing main-window context menu (`PlayerSession.openMenu`): a checked `Radio mix` item and a `Transition length` submenu with 1, 2, 3, 5, 8 and 10 seconds. Unchecking selects Original / Album. Add a short tooltip/status description explaining that Radio mix removes edge silence and overlaps songs. Keep WSZ bitmap layouts unchanged. The visible duration and selected mode must agree in every window; preferences persist through restart. No DSP thresholds or decoder terms in this basic UI.

## Audible behavior and limits

- Edge detection is applied to decoded, resampled PCM before EQ/volume. Interior quiet passages are never trimmed. Original files are never changed.
- Initial detector defaults: 10 ms windows; a window is quiet only if the maximum absolute sample across **both** channels is below -60 dBFS; a removable edge run must last at least 150 ms. Keep a 20 ms boundary guard and use a short de-click ramp where a cut requires it. These conservative constants need listening calibration before acceptance; quiet musical material cannot be classified perfectly by amplitude alone.
- A fade is not the same as silence. Keep its audible content and overlap it with the successor. V1 uses the selected overlap length; it does not promise beat matching, tempo matching, source separation, loudness normalization, or semantic recognition of an authored fade.
- After edge trimming, overlap `min(requested, outgoing playable duration / 2, incoming playable duration / 2)`. This leaves room for successive transitions and guarantees no three-track overlap. At an integer-frame rounding boundary, prefer a shorter overlap. Extremely short clips use a de-clicked join, not a fabricated long fade.
- Start with complementary linear gains: `out = 1 - t`, `in = t`, `mix = out*A + in*B`. This avoids adding gain above the input peak bound for correlated full-scale sources. It can create a perceived loudness dip for unrelated or already-fading music: validate that explicitly by listening; do not silently switch to equal-power ramps without a clipping/headroom design. Existing EQ clipping behavior is a separate concern.
- An all-silent track can be skipped only after confirmed complete analysis in Radio mix. Bound traversal to at most one queue cycle, including repeat/shuffle; an all-silent queue ends with an explanatory status instead of spinning. Decode failure is still an error, never classified as silence.
- Apply leading trim when starting a track normally and on automatic/manual next/previous. An explicit seek honors the requested source position, even inside quiet material. The last track without a successor ends at its trimmed endpoint; no invented overlap or extra final fade.
- Position remains the position in the **original source**, and duration remains original duration. Skipping a two-second intro starts at about 0:02. During overlap expose both track identities/positions and transition progress. The main title/current-row changes once at the overlap midpoint; the incoming position is then already nonzero. This is intentional and testable, not a reset to a misleading 0:00.

## Native design

Keep the existing Rust owner thread, native queue selection, continuous 48 kHz stereo output, generation cancellation and post-mix EQ/analyzer chain. Flutter sends preferences and renders snapshots; it never schedules an audible boundary.

The current `Chunk` belongs to one `Track`, and `set_queue` preserves samples solely by that identity. A mixed chunk cannot be represented safely by just relabeling it: it has two source positions and depends on two queue entries. Extend the model deliberately before adding gain arithmetic.

1. Add a typed transition configuration and validated bridge setter: mode plus overlap duration. Persist it in `PlayerController`'s existing JSON state, restore before preparing playback, and regenerate FRB bindings. Preferences have a revision separate from source position.
2. Add a cancellable background boundary analyzer. A complete streaming decode determines first/last audible positions without retaining a whole PCM file; reuse the playback decoder/normalization behavior so boundary frame units match. Initially prefer correctness over approximate container-duration/seek heuristics. Analyze current and selected successor only, one analysis task at a time. Cache at most 128 metadata results keyed by canonical path, size, modification time and detector version; retain no full-file PCM and reject results after identity/generation changes. File changes while reading invalidate the result.
3. Boundary analysis must not gate normal playback startup. Decode the first audible prefix within a bounded startup preparation budget (initial target 200 ms additional work on local fixtures); if exhausted, start original content and report a degraded transition state. Full edge analysis runs while the current song plays. For prepared transitions, decode only the required outgoing tail/incoming head into bounded buffers. The analysis worker and playback decoder have separate cancellation paths; playback refill has priority.
4. Add an overlap planner and mixer on the worker side. Hold unmixed source buffers until a transition commits, attach both source spans plus generation/revision to mixed packets, and publish prepared PCM only. Cap the extra transition PCM at 16 MiB (two 10-second stereo f32 windows require about 7.68 MB) plus the existing output buffer; release buffers after each transition/cancellation. Bound pending packet count as well as samples. Device callbacks do no analysis, file access, allocation, or blocking waits.
5. A transition becomes committed when its first mixed frame is consumed, not when prepared. The snapshot includes phase (`idle`, `preparing`, `overlapping`, `fallback`), outgoing/incoming identity and source position, progress, and fallback reason. Halfway title handover and end-of-overlap ownership happen in native sample time. UI polling observes them.
6. If analysis or successor preparation misses the mixing deadline, keep current audio moving and use the existing technical gapless path where data is ready. Do not wait for analysis or replay consumed audio. Report `Radio mix unavailable for this transition` with a concise reason. A preparation/decode error retains existing visible error semantics. Unknown-duration or slow files are not promised a successful mix without evidence; the supported local acceptance fixtures must not fall back.

The full-decode analysis strategy adds I/O/CPU, so the first implementation checkpoint must measure it against playback-only decoding on the same files. If it cannot meet the startup/refill/performance gates, replace it with verified seek-assisted boundary analysis or reuse of playback analysis before continuing UI work. Do not enlarge buffers without bounds or hide fallback rates to make tests pass.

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

Track the queue **occurrence**, not merely the file path, in the transition state: duplicate files and repeating one track have distinct positions/participants. Review the existing path-based queue assumptions as part of this change. A single-item repeat overlaps two decoder instances of that entry; no third instance may become audible.

## Implementation checkpoints on the same branch

1. **Native contract and analysis prototype:** configuration/state types, queue occurrence identity, edge detector with fixtures, cancellable bounded analysis/cache, startup/I/O/CPU measurements. Commit evidence and findings before building the mixer.
2. **Audible native transition:** bounded two-source PCM mixing, exact source clock handover, all transport/queue invalidation semantics, deterministic rendered-output tests. Preserve the existing Original-mode gapless tests. Commit the working native slice.
3. **Product controls:** generated bridge, controller persistence/migration, menu and cross-window state, source-time display and fallback explanation. Test missing/corrupt settings and native errors. Commit the usable Windows feature.
4. **Release validation and handoff:** real device smoke, rendered-output evidence, listening, six-skin/panel regressions and controlled performance comparison. Update Story06/roadmap, PR scope and merge recommendation only from those results. Commit final evidence; Joe merges manually.

Named EQ presets remain a separate unfinished Story06 requirement. Android, streaming and other platform validation are outside this Windows feature slice.

## Acceptance evidence

The previous zero-player-added-samples measurement proves only the technical baseline. New acceptance must compare the actual rendered PCM against content-aware expectations:

| Fixture / scenario | Required evidence |
|---|---|
| A with 5 s fade + 2 s trailing silence; B with 2 s leading silence | At default settings, B's audible opening overlaps A's playable tail for the calculated interval; source edge silence is absent except the documented guard; both sources are present in the mix. |
| Known decoded frame counts, including mixed sample rates and mono/stereo | Output length equals sum of trimmed playable frame counts minus planned overlap; reference gains/source offsets match rendered samples within float tolerance. |
| Nonzero low-level tails, music in one stereo channel, quiet intro, interior pause | No trim based on the other silent channel; internal pauses retained; detector decisions documented and listening checked. |
| Unrelated signals, identical/in-phase and antiphase full-scale signals | Mixer never exceeds the input peak bound before EQ; gain ramps are continuous. Document possible phase cancellation and loudness dips instead of calling the mix perceptually perfect. |
| Short, silent, one-track-repeat, duplicate-path and 100 tiny-track queues | No negative overlap, three-way mix, busy loop, runaway memory or identity confusion. |
| Queue changes, pause/seek/stop/removal at beginning/midpoint/end of overlap | Exact state/clock rules above, no stale audio revival or late snapshot rollback. |
| Original / Album mode | Existing PCM reference and zero inserted-gap fixtures unchanged; source silence preserved. |
| Slow/failed analysis, modified/deleted files, unknown duration | Bounded cancellation/memory, explicit fallback/error, no analysis-induced audio waiting. |
| WAV/FLAC/MP3/OGG | Exercise real decoded boundaries. Separate decoder padding from authored silence and report codec-specific limitations; no blanket sample-perfect codec claim. |

Add a dedicated radio-mix smoke entry point/script using the existing temporary-Release-and-restore workflow. It must cover the real bridge, menu choice/persistence, native overlap telemetry, exact title handover, pause/seek/stop, queue changes, EQ and post-mix spectrum. Capture reproducible rendered PCM separately for listening and numerical assertions; telemetry alone cannot prove an audible overlap. Keep the test entry point out of the normal executable.

Run the existing commands plus the planned new smoke:

```powershell
.\tests\run-tests.ps1 -SkipPubGet
.\tests\run-gapless-smoke.ps1
.\tests\run-release-smoke.ps1
.\tests\run-visualizer-smoke.ps1
# To be added by this feature; does not exist yet:
.\tests\run-radio-mix-smoke.ps1
```

Performance protocol: paired Original/Radio runs of the same long and short local files on the same host, cold and warm analysis cache, with spectrum on and off. Record time to first audio, CPU, private bytes, underruns, fallback count and cancel/shutdown latency. Initial targets: no underruns/fallback in local acceptance fixtures; extra startup work <=200 ms; extra transition PCM <=16 MiB and bounded metadata; no growing memory across 100 transitions; existing Release shutdown/visualizer guards remain satisfied. Report the mix/analysis CPU cost separately. The previous 1.0113% visualizer delta did **not** establish the historical <1% target or CPU non-regression and must not be reused as proof for this feature.

Manual sign-off: listen to an authored fade-to-silence pair, a hard-ending pair, a quiet intro and a continuous live album in Original mode. Check for dead air, clipped attacks, abrupt cuts, pumping and excessive dips at 1/5/10 seconds. If the chosen ramps/detector fail this, tune and repeat the content tests before claiming the radio feature complete. No physical-output claim follows from muted automation alone.

## Code map and related documents

- `native/audio_engine/src/gapless.rs`: existing stream/queue/generation rules; extract new detector/planner/mixer into focused modules rather than growing this file indefinitely.
- `native/audio_engine/src/player.rs`, `native/audio_engine/src/api/player.rs`: native configuration, commands, snapshots and shared output chain.
- `lib/services/player_controller.dart`: backend facade, commands, JSON persistence and snapshot adoption.
- `lib/services/player_session.dart`: menu, main-window ownership and auxiliary-window synchronization.
- `tool/gapless_smoke.dart`, `tests/run-gapless-smoke.ps1`: existing Release harness pattern to reuse.

See [technical gapless evidence](gapless-playback.md), [Story06](stories/story06-gapless-playback-equalizer.md) and [roadmap](implementation-tasks.md). Until the checkpoints above are implemented and evidenced, PR #7 contains a useful baseline plus a plan, **not the completed radio-style feature**.
