# CA-MAN-001 — bounded seek correction

Joe reported a short audible congestion after seeking local music on Android,
with the displayed target position otherwise correct. The original file format,
repeatability and independent physical reproduction remain unknown. This work
starts at integrated `develop` `b264ee6` and addresses one demonstrated source of
repeated seek work. Physical listening is still required to accept the reported
symptom as resolved.

## Reproduced cause and change

The full and shaded Seek sliders called `onSeek` on pointer down and every
pointer move. A widget regression with 19 moves recorded **20 intermediate seek
commands before release**. `PlayerController.seek` serializes each command;
Rust `Command::Seek` opens a decoder and prepares a replacement PCM stream for
each target. A drag therefore repeatedly replaces audio rather than retaining
only its final target.

Seek now previews the thumb locally while held and sends **one final command on
release**. Cancel sends none; an unrelated second pointer cannot commit or cancel
the active gesture. Changing playback occurrence, Stop/EOF or disabling seek
cancels a pending gesture; ordinary metadata/position updates keep the preview.
Tap still seeks, and keyboard/accessibility steps remain
immediate. Volume, balance and EQ retain continuous adjustment. The Rust owner,
controller/session serialization, native decoder and transition DSP are unchanged.

The behavioral regression failed before the change (20 commands) and passed
afterward (one on release, none on cancel). It also covers the shaded slider,
second-pointer isolation, track/Stop/EOF cancellation, keyboard stepping and
continuous volume adjustment.

## Native PCM investigation

`native/audio_engine/src/seek_pcm_tests.rs` generates disposable stereo WAV and,
in the opt-in matrix, encodes FLAC/MP3/OGG with ffmpeg. It uses the real local
decoder and prepared 48 kHz stereo stream. Inputs cover 44.1/48 kHz, Original,
Crossfade and Beat-synced modes, and 0/1/19/20/21/1000/2399/2400 ms targets in
2.4-second files. The standard WAV subset is self-contained; expanded codecs
require ffmpeg on PATH.

Prepared PCM is compared with a separately opened, seeked and rate-converted
decoder. A second comparison uses a slice of full sequential decoding to expose
decoder startup/position behavior independently of the Stream adapter. Synthetic
samples are counted while consuming at a paced callback rate. This does not
measure a physical Android audio device or prove that every musical seek is
inaudible. In particular, a discontinuous source-position jump need not be
waveform-continuous.

The expanded probe passed **192 unique cases**, plus the standard WAV subset's
48 repeated cases. Every prepared prefix was bit-exact to the fresh-seek
reference, with **zero inserted synthetic samples** in this run. Separate lifetime
checks in all three modes confirmed distinct old/new stream state and PCM at
0/1000 ms; dropping the old stream set shutdown and released its worker reference
within the two-second bound while the new source continued. This checks source
lifetime, not output-backend swap ordering.

WAV/FLAC in-file raw seeks matched sequential PCM exactly. MP3 raw startup
differences disappeared by 40 ms in these probes; OGG had native seek offsets
(44.1 kHz diagnostic alignment: 128 or 1024 frames at the sampled positions).
Exact endpoint seeks could retain one stereo frame for WAV/FLAC/MP3; the observed
OGG endpoint reached EOF. These measurements do not establish the cause of Joe's
audible report and do not justify changing decoder/DSP behavior in this slice.

## Validation receipt — 2026-10-31

- Active Flutter analysis: clean.
- Android debug APK build: passed, requested `android-arm64`; no install or
  physical listening performed. SHA-256:
  `ffc39ff1d2fbef7c59fbd6c1134c3a570e10bbab9f0fb28140c2b63b9c995365`.
- Expanded native PCM probe: 3/3 tests passed in 32.99 s.
- Native workspace: 133 passed, 21 opt-in tests ignored; no failures.
- Real Windows output owner load/paused seek/Stop/replay/EOF check: 1/1 passed
  with muted playback. This is no audible-quality claim.
- Focused internal review found the pending-gesture occurrence issue described
  above; its correction and follow-up review have no remaining actionable
  findings. This is internal review, not a submitted GitHub approval.
- Final serial Flutter regression: **641/641 passed** in 2 min 55 s. The APK
  above includes the review follow-up. Dependency lockfiles are unchanged.

Local ignored evidence: `build/seek-analyze.log`, `build/seek-flutter-all.log`,
`build/seek-android-build.log`, `build/seek-native-workspace.log`, and
`build/seek-windows-owner.log`, `build/seek-identity-regression.log`, and
`build/seek-audio-congestion/native-seek-pcm.log`. These are local receipts and
are not required clean-clone inputs or published artifacts.

## Repeatable checks

From the repository root:

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1 --timeout 2m
cargo test --manifest-path native/Cargo.toml --workspace --locked --offline -- --test-threads=1
cargo test --manifest-path native/Cargo.toml -p rust_lib_cross_amp seek_pcm_tests --locked --offline -- --include-ignored --nocapture --test-threads=1
flutter build apk --debug --no-pub --target-platform android-arm64
```

Optional real Windows output check (muted):

```powershell
cargo test --manifest-path native/Cargo.toml -p rust_lib_cross_amp native_device_load_seek_stop_and_eof_round_trip --locked --offline -- --ignored --nocapture --test-threads=1
```

## Magyar kézi smoke — Windows és Android

A javított jelöltet használd; a korábban telepített telefonos build nem tartalmazza
automatikusan ezt a változást. A debug APK fordítási bizonyíték, nem azonos-kulcsú
telefonfrissítés. A meglévő alkalmazást és adatokat ne töröld; tényleges telefonos
próbához adatmegőrző, azonos aláírású jelölt szükséges.

1. Halk hangerővel indíts saját vagy generált helyi WAV/FLAC/MP3/OGG fájlt.
   Original módban húzd a seeket lassan előre/hátra, és tartsd lenyomva. A
   csúszka kövesse az ujjat/egeret; a hang addig folytassa az aktuális részt.
2. Engedd fel. Egyszer ugorjon a végső célra. Hallgasd meg az első fél
   másodpercet; jegyezd fel, marad-e torlódás, recsegés, ismételt hang vagy csend.
   Rövid érintéssel/kattintással is próbáld ki, majd a szám elejét és végét.
3. Pause állapotban keress új helyet: maradjon csend és paused állapot; Play
   innen folytasson. Próbáld a Stop → Play és Next műveleteket is.
4. Ismételd Crossfade és Beat-synced módban két véges számmal, az átmenet
   közelében is. Windows shaded módban a keskeny seek-sávot is próbáld.
5. Hangerőt húzva maradjon folyamatos a változás. Élő rádión maradjon tiltott
   a seek. A meglévő queue, média, profil és beállítások maradjanak meg.

Hiba esetén add meg a jelölt commitját/buildjét, platformot, fájlformátumot és
sample rate-et, átmenetmódot, célpozíciót, valamint hogy húzáskor vagy felengedés
után jelentkezik. A helyes kijelzett idő önmagában nem sikeres hangpróba.

Related: [manual acceptance inventory](manual-acceptance-2026-10-28-hu.md),
[integration handoff](merge-handoff-2026-10-31.md).
