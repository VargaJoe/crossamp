# Karaoke K1 — offline lyrics and optional LRCLIB search (unreleased)

K1 adds imported LRC/plain lyrics, recording-specific correction and a shared
source-time stage on Windows and Android. It retains the existing queue and Rust
audio owner. Optional LRCLIB discovery downloads user-selected lyrics for local
offline use. [K2](karaoke-k2.md) adds lyrics editing and practice.
Microphone, recording, AI, casting and
package transfer belong to later milestones. The public beta is unchanged.
See [the original design](karaoke-plan.md) and [validation receipt](karaoke-k1-validation.md).

## Workflow

Add local music, then **Player menu → Karaoke · offline lyrics and stage…**
on Windows, or **More → Karaoke settings** on Android.
Choose an occurrence and **Import lyrics…**. Import/preview never start audio.
An open stage, including the settings preview, follows the main player on both
Windows and Android. Ordinary Play/Next/Previous and automatic queue advance
select the current song's saved lyrics. Opening a stopped/paused stage never
starts audio; opening it during music keeps the source and position. **Play
selected** in settings is an ordinary playback action, including for songs that
have no lyrics. The preparation selection remains independent of the live song.
Each playback identity is reverified before showing saved lyrics; changed bytes
cannot reuse the old association. Missing lyrics show a calm **No lyrics for this
song** while music continues. Technical diagnostics stay in settings.

Windows provides resizable operator and **Detach stage** windows. Detached
presentation hides the settings preview; closing/reattaching restores it. The stage monitor
button selects a connected screen; fullscreen uses that screen. F/F11 enter and
Escape leaves fullscreen. Windows returns an off-screen stage to an available
monitor after disconnection. On Android the primary **Karaoke** icon toggles a
stage below the main player, like **Visualization**. Ordinary music Play starts
its lyrics; enabling a stopped stage does not play audio, and enabling it during
playback keeps the existing source and position. **Karaoke settings** opens
settings and stage together. **More → Fullscreen karaoke** opens the stage
directly; Back returns to the main composition without pausing music.
Orientation/system UI are restored on disposal.
Closing the last surface cancels lyric verification and restores the ordinary
transition preference while music keeps playing. Closing only the operator
while a stage remains keeps the session. Android backgrounding reduces clock
polling; resume reanchors. Existing background audio policy still applies.

The stage shows grouped simultaneous lines, previous/current/next lines, title
and next song. A blank timed cue denotes an instrumental break. Before the first
cue it shows a waiting/break state. Plain text is an untimed sheet; K1 never
invents word timing. Adjustable 24–96 logical-pixel text respects system text
scale. Combined mobile panes fit the current cue into the available stage while
retaining the preferred font for larger views. All imported content renders as text.

Android's primary toolbar is **Main player, Playlist, Visualization, Karaoke,
More**. The More actions are **Fullscreen player, Fullscreen visualizer,
Fullscreen karaoke, Equalizer, Visualization settings, Karaoke settings**.
The main player's built-in menu remains inside the panel. See the
[component and layout contract](components-and-karaoke-layout-2026-11-01.md).

## LRCLIB search and download

On Windows and Android choose **Search LRCLIB…** in the karaoke operator.
The selected recording's artist/title prefill an editable query. Only **Search**
sends that text to [LRCLIB](https://lrclib.net/); opening the dialog or typing
does not send requests. No audio, file paths, library scans or account data are
uploaded. No key or account is needed. Existing Android INTERNET permission is
reused; no new platform permissions or dependencies are added.

Results show artist, album, duration and timed/plain/instrumental availability.
A duration difference greater than two seconds is prominently marked; choose
the matching studio/live/remix version yourself. Select a result to preview the
complete text already downloaded by Search, then **Save LRC for this track**
(or **Replace saved LRC**) to
accept the exact previewed bytes into the existing app-private immutable store.
There is no second file chooser. Plain text is an explicitly labelled untimed
fallback, and instrumental/empty records cannot save blank assets. A claimed
timed result must contain valid LRC timestamps. Search, preview and saving never
start playback. Saving lyrics for the current song updates an already-open stage
automatically. Saving another song does not change the live stage.

Accepted assets are named `LRCLIB-<record-id>.lrc` (or `.txt`), preserving the
provider ID as provenance. Recording-byte identity and per-recording delay work
as for manual import; replacing lyrics retains the correction. They survive
restart and work offline. Provider licensing/availability does not establish
blanket permission to redistribute third-party lyric content.

`LrclibClient` uses the [documented API](https://lrclib.net/docs): fixed verified
HTTPS origin, identifying User-Agent, sequential requests with 250 ms spacing,
15 s request timeout, 4 MiB response and 1 MiB per-lyric bounds. Redirects are
rejected. HTTP 429/503 Retry-After is honored, with no automatic retry loop.
Search downloads the complete bounded result set; previews reuse those exact
records and do not issue another GET. Errors remain visible/retryable and never
replace accepted lyrics. A canceled
request can be followed by another result selection. Selection changes, operator
close and disposal abort pending work; closing the operator while a stage stays
open preserves the stage/audio but cancels its discovery/import operations.
An import already saving cannot be invalidated by a competing preview.

Windows child engines use owner RPC for search, preview and acceptance; only
the owner writes karaoke storage. Android uses the same methods in-process.

## LRC and correction contract

- Strict UTF-8/BOM; original bytes and decoded text are retained.
- `[mm:ss]`, one-to-three decimal digits and colon fractions; multiple leading
  timestamps create separate cues. Stable sorting retains duplicates/input order.
- Metadata and last-valid whole-file `[offset:N]`: positive imported offset
  **advances** lyrics, normalized time = timestamp − N. Negative times survive.
  See the [interoperability fixture](../test/fixtures/karaoke/README.md).
- Malformed tags, mixed untimed lines and reordering produce bounded warnings.
  Limits: 1 MiB UTF-8, 10,000 cues, 16 KiB per line.
- **Lyrics earlier/later**, Reset and bracket-left/right adjust per-recording
  delay in 50 ms steps within ±10 s. Positive UI delay **delays** text. Compare cues
  against `source position − song delay − display delay`.
- Display calibration is separate and session-only. Calibrate while watching and
  listening on the named output/display. Source snapshots do not measure speaker
  or TV latency; recalibrate after changing output or DSP.

## Owner, clock and cancellation

`PlayerController` serializes transport/settings; `PlayerSession` distributes
state to display-only engines. Native `player_set_karaoke` keeps Original separate
from the saved normal preference: no crossfade, beat stretching or edge trimming.
Preference edits during karaoke are saved normally; exit restores the latest
choice. Startup never restores active karaoke or autoplays.

Native generations identify prepared occurrences. Seek/load/Stop/replay/repeat,
removal, output replacement and failure replace/discard clocks. Source position
counts consumed original PCM, including original silence, excluding prefetch and
inserted underrun silence. Pause/stall/EOF/stale callbacks freeze advancement.
These counters precede hardware output latency.

One active-only 20 Hz owner feed supplies source anchors; ordinary state remains
250 ms. Android receives direct in-process anchors. Each visible active Windows
display pulls the same owner anchor at 20 Hz with one unresolved IPC maximum;
these reads never poll native again. Both RPC intervals map to the receiving
isolate's monotonic request/receipt midpoint. No unrelated epochs are subtracted.
Half RTT contributes to position/uncertainty; the full cross-window RTT is
deducted from the owner's remaining sample lifetime. A slow/missing owner cannot
build a request queue. RPCs over 100 ms invalidate timing. Ordinary fullstates
cannot renew the sampled deadline; missing anchors stop extrapolation within
250 ms. Physical raster/display/speaker delay still needs calibration.

Device callbacks advance in blocks. An unchanged generation/occurrence/asset/
correction cannot flicker backwards across a cue edge for a ≤100 ms anchor
correction; a larger backstep shows waiting. Source position/rate remain unchanged,
so later thresholds accumulate no phase bias. Timing edits and discontinuities
reset this forward-only line gate.

A dedicated transport revision prevents late starts; ordinary overlapping
volume/EQ/preference edits keep playback running. Closing the last surface covers
Start's first awaited pause too. Import/lookup use cancellable selection tickets.
Late offset saves update their recording/aliases without replacing a new song.

## Storage and platform access

Independent app-private storage: `<support>/karaoke/karaoke-v1/assets/` contains
immutable original lyric bytes named by SHA-256; `recordings/` holds versioned
`<recording-sha256>.<revision>.json` records. Full recording-byte SHA-256 identity
is separate from title/path/queue occurrence. Identical copies share lyrics and
delay; changed bytes need an association under the new identity. Rename/relink
retains verified identity. Bounded stat-verified caches cannot detect deliberate
byte edits preserving every observed stat field.

One hash worker cooperatively cancels after bounded 64 KiB reads and closes its
Windows file handle before acknowledging cancellation. Writes flush unique
staging files then rename to new revisions; restart ignores incomplete staging
and can recover a prior intact record/asset. Latest three correction revisions
and accepted originals remain. There is one repository writer; power-loss
durability has no physical qualification. Player/library/source files are untouched.

Android uses actual ACTION_OPEN_DOCUMENT via `AndroidFileAccess` for `.lrc`/`.txt`,
with a 1 MiB copy limit. Accepted private copies survive provider revocation.
Cleanup targets only the new operation's managed staging directory. Device Link
does not acquire karaoke assets.

## Verification tools

Focused Flutter tests: `karaoke_assets_test.dart`, `karaoke_content_test.dart`,
`karaoke_session_test.dart`, `karaoke_session_races_test.dart`. Native decoded-PCM
fixtures are in `gapless.rs`/`player.rs`. `tool/generate_karaoke_reference.py`
generates owned 1220 s WAV/LRC fixtures. `tool/karaoke_smoke.dart` refuses existing
profiles and runs muted actual Windows output plus a separate Flutter stage.
Its post-frame probe records build/source bounds and current frame submission
elapsed time. The gate retains both early bounds and the later same-generation
native receipt as a conservative late bound. The independent
`tool/verify_karaoke_measurement.py` also checks old-probe rows without current
paint duration using this joint bound, 95% cue coverage and no repeated cue paints.
Raster completion, physical pixels and sound are excluded.
`tool/karaoke_android_smoke.dart` is an isolated ARM64 runner; successful
compilation alone does not establish runtime behavior.

## Magyar kézi smoke

Online kiegészítés PC-n és Androidon: Karaoke → Search LRCLIB…; megnyitás és
gépelés még ne indítson hálózati keresést. Search → megfelelő verzió → előnézet →
Save LRC for this track. Ne kelljen fájlválasztó, és a mentés ne indítson zenét.
Próbálj más hosszúságú/remix találatot, sima szöveget és üres találatlistát is.
Meglévő szövegnél az új elfogadás csere legyen, az időkorrekció maradjon meg.
Cancel request után lehessen új előnézetet kérni. Indítsd újra az appot offline:
a már mentett szöveg továbbra is működjön. Telefonon a Vissza először a keresőt
zárja be; a karaoke oldal maradjon elérhető.

1. Adatmegőrző buildet használj. A debug APK más aláírása miatt nem feltétlenül
   telepíthető a publikus példány fölé. Ne töröld a személyes appot/adatokat.
   A seek PR33 teszt-APK-ja külön marad.
2. Adj hozzá eldobható helyi zenét. Player menu → Karaoke. Importálj UTF-8 LRC-t,
   majd sima `.txt`-t. Import ne indítsa el a zenét. Nézd meg a hibás timestamp
   figyelmeztetését, az egyidejű sorokat és az üres instrumental cue-t.
3. Nyisd meg a stage-et, majd a főlejátszó Play gombját használd; a dalszöveg
   automatikusan kövesse az aktuális dalt. Hallgasd/figyeld a szinkront. Lyrics later +50 ms késleltessen,
   earlier −50 ms előre hozzon; Reset nullázzon. Offline újraindítás után a dal
   korrekciója maradjon, autoplay ne legyen.
4. Pause, seek mindkét irányba, Stop/Play, Next/Previous, repeat, aktív dal törlése:
   ne maradjon régi szöveg/késői hang. Azonos felvétel két occurrence-e ossza meg
   a dalszöveget és korrekciót.
5. Windows: stage méretezés, monitorválasztó, második kijelző, fullscreen/Escape,
   kijelző le/felcsatlakozás. A konkrét TV/hangút késleltetését külön Display
   calibration lépéssel állítsd be.
6. Android: valódi SAF; fullscreen landscape; Back először fullscreenből, majd
   playerre. Háttér/előtér, recreation, audio-focus vesztés/visszatérés ne indítson
   második ownert vagy váratlan hangot.
7. Karaoke alatt változtasd a normál transition preference-t: effektív Original
   maradjon. Az utolsó stage bezárása a legfrissebb mentett választást állítsa
   vissza a zene megállítása nélkül.

Fizikai második kijelző/leválasztás, telefonos SAF/Back/recreation és hallgatási
kalibráció csak tényleges eszközpróbával fogadható el.
