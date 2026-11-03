# Karaoke follows the main player — PR34 follow-up

## Behavior

Opening the stage means karaoke is enabled. The Windows detached stage and
settings preview, and the Android root/settings/fullscreen presentations all
consume the main player's current track. No per-song start or selection is needed.
Opening a paused/stopped stage is passive. While music is playing, attachment
verification and transition to Original happen in place without Pause, reload,
seek or Play. Ordinary Pause, seek, Stop, Next/Previous and automatic EOF queue
advance drive the same stage. A song without lyrics keeps playing and displays
`No lyrics for this song`; waiting/loading states are calm audience messages.
Exceptions and source-clock diagnostics remain off the audience display.

Settings prepares a separate selected recording for search/import/correction.
`Play selected` is an ordinary transport action and works without lyrics. Saving
lyrics for the playing song updates its open stage; preparing or saving another
recording leaves that stage intact. An independent window hides the settings
preview; reattach/close restores it. Closing the last presentation restores the
user's transition preference without pausing music. No separate lyrics on/off
switch is needed for this contract: stage visibility is the switch.

## Implementation and appearance

`PlayerSession._reconcileKaraokeStage` now applies on both platforms and for a
settings-only preview. Visibility/path/source-generation/transport-revision
tickets cancel stale lookups and in-place entry. Recording fingerprints are
rechecked before showing old associations. The prep snapshot stays independent
of `karaokeStageSnapshot`. Windows settings receives both snapshots over IPC;
its pull-based remote clock uses the live track, even while preparing another
recording. No new Rust audio owner, schema, network request or permission.

The operator uses compact square palette-colored PREPARE A SONG, MAIN PLAYER,
LYRICS & TIMING and STAGE sections. The shared classic window frame, selected
skin/scale/resize indicator remain. Desktop controls are denser; Android retains
48px touch targets and large-text layout. Audience lyrics remain large/readable.

## Verification

Focused core and UI regression, full sequential Flutter tests and full analysis
are recorded under ignored `build/karaoke-seamless-20261103/`. The muted Windows
real-owner integration runner is `tool/karaoke_follow_playback_smoke.dart`: it
creates owned WAV/LRC fixtures in a fresh isolated profile, exercises automatic
main Play and natural EOF, different prep/live selections, missing lyrics,
Pause/resume, detach/reattach/close/reopen and fullscreen. It also checks decoded
PCM and actual independent-stage painted cues. It does not qualify speaker or
physical display latency, human listening, or Android runtime by inference.

The actual Windows run at `windows-smoke/run1/result.json` passed all those
checks: decoded PCM peak 0.6183, six painted cue groups, automatic Play/EOF,
independent preparation, pause/resume, passive missing-lyrics behavior,
detach/reattach/close/reopen and fullscreen enter/exit. Four rendered PNGs
include the detached operator, its reattached live preview and missing-lyrics
stage. This short functional run does not renew the older 20-minute timing
qualification. Read-only integration review's two cache findings were corrected
and held-lookup regressions passed; final stage status follows actual playback,
including songs that do not enable the timed source clock.

Final verification: **837 sequential Flutter tests passed**, complete
`dart analyze lib test tool` clean; the final held-cache/transport subset passed
19/19 and audience content/status subset 24/24. Earlier targeted UI integration
passed 38/38. Native Rust/Kotlin and dependency locks are unchanged in this
follow-up. Normal entry-point Windows Release and same-key ARM64 v13 are the
local test candidates; exact source/artifact/install receipts belong in
`build/karaoke-seamless-20261103/final/handoff.json`.

Reproduce the runner with a new absolute directory per run (existing profile
or fixture files are refused), sibling `profile` and `fixtures`, and a complete
copied Windows Release runtime:

```powershell
flutter test --no-pub --concurrency=1
dart analyze lib test tool
flutter build windows --release --no-pub -t tool/karaoke_follow_playback_smoke.dart `
  --dart-define=CROSSAMP_TEST=true `
  --dart-define=CROSSAMP_TEST_SUPPORT=D:/absolute/NEW/profile `
  --dart-define=CROSSAMP_LIBRARY_FIXTURE=D:/absolute/NEW/fixtures `
  --dart-define=CROSSAMP_SMOKE_OUTPUT=D:/absolute/NEW/result.json
flutter build windows --release --no-pub
./tools/build-android-release.ps1 -BuildNumber 13
```

## Manual smoke

1. Open stage while stopped; use main Play on a song with saved lyrics. They
   appear automatically. Seek, Pause/resume and let the queue advance.
2. Prepare another song in settings while the first plays. Its selection must
   not replace audience lyrics. Save lyrics for the current song and check the
   already-open stage without pressing another Start.
3. Play a song without lyrics: music continues and the projected stage gives a
   short, nontechnical message. Go to a song with lyrics: automatic recovery.
4. Detach/reattach, enter/leave fullscreen, then close the last stage: music
   continues. Repeat root/settings/fullscreen roles on Android.

## Timing granularity

The current `LyricCue` and LRC renderer support whole-line times only. They do
not infer word/syllable times. Syllable coloring needs a bounded timed-segment
model, importer and renderer, plus input with actual segment times. ASS karaoke
is one documented option: [Aegisub's karaoke tags](https://aegisub.org/docs/latest/ass_tags/#karaoke-effect)
specify per-syllable durations and either instant coloring or a fill sweep.
Format expansion is future work, separate from the automatic-stage fix.
LRCLIB's current [record documentation](https://lrclib.net/docs#lyrics-record-fields)
also exposes `hasWordSync` and a Lyricsfile YAML document with `lines[].words`;
the existing CrossAmp integration currently imports only line-timed `syncedLyrics`
or plain text. Word timestamps can support word highlighting; true syllable
highlighting additionally requires syllable boundaries and timing in the input.

## Fullscreen canvas — 2026-11-03

Fullscreen uses the bounded presentation layout at every aspect ratio, including
large/tall desktop monitors. CROSSAMP/title stays at the safe top-left and font/
fullscreen controls at top-right, with an eight-logical-pixel margin. Chrome does
not scroll or center with the lyrics. The lyric viewport fills all remaining
width and height; the current cue fits that viewport without lowering the user's
stored font preference. Previous/next groups appear when space permits. Device
safe-area insets remain respected; the black stage backdrop fills the display.
This supplies a stable canvas for later multi-line/fade/effect work without
implementing those new effects or changing playback/timing behavior.

This follow-up passed **112 focused karaoke tests + 12 actual-font render
cases** and complete analysis. New geometry cases cover 1920x1080, 2560x1440,
1080x1920 and 640x320 at text scales1/2. They assert edge chrome positions, full
viewport bounds, readable current cue, visible surrounding groups on roomy
screens, and retained font preferences after resizing. The gallery also covers
801x360 and the existing mobile root/settings/imported palette. Final receipts
and normal Windows / same-key ARM64 v14 candidates are under ignored
`build/karaoke-fullscreen-20261103/`. The earlier837 full-suite pass belongs to
the preceding659d11f source; this presentation-only follow-up uses proportionate
targeted regression and fresh real Windows/fullscreen capture.

Manual check: main Play → stage → F11; brand/title and controls must remain at
the top edges while lyrics use the remaining full canvas. Enlarge lyrics, rotate
Android and exit/re-enter fullscreen: current cue stays visible and playback
keeps its position. Later fades/effects and physical projector latency remain
separate work/acceptance.
