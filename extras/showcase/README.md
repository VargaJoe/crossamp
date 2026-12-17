# CrossAmp player demo

[Watch the 20-second film](../../website/media/crossamp.mp4) ·
[Get Night Shift](../night-shift/README.md)

Save [Halo Drift](CrossAmp%20-%20Halo%20Drift.milk) or
[Silkwave](CrossAmp%20-%20Silkwave.milk) as a `.milk` file and use the
player's preset import. Each file works independently. Neither needs textures.
Both use projectM composite shaders. Results depend on the graphics driver
and device. We checked these imports and renders on Windows.

- **Halo Drift** draws sixteen fine ribbons around a moving ring. The bass
  opens the ring and treble puts ripples on its edge.
- **Silkwave** layers twenty-four lines of indigo, violet and amber.
  Bass changes the height of the swells and midrange bends the lines.
- **Overdrive** is an original deep house instrumental at 120 BPM. The
  [score and synthesizer](overdrive.py) generate its pulsing bass, electric
  keys, percussion and short echoing phrases from oscillators and seeded
  noise. The playlist also contains three mixes rendered from the same score.

## What the camera shows

| Time | Picture |
| --- | --- |
| 0–5 s | Overdrive plays in Night Shift. The EQ and playlist snap to the player. All three move together. |
| 5–10 s | The windows separate. The actual **Attach panels** command stacks them, then the group moves again. |
| 10–14 s | Halo Drift rendered with stereo samples from the same score. |
| 14–18 s | Silkwave with the following four seconds of music. |
| 18–20 s | The Signal gate mark and the two website addresses. |

The Dart capture tool moves real Windows panels programmatically. After each
move, it passes measured native bounds to the same `moved` handler used by
interactive dragging. It verifies snapping, the separate `attach` command
and group movement. The edit places the captured panel pixels at these
recorded positions against an original background. The movement is scripted
and does not test physical mouse input. The EQ and playlist contents remain
fixed while the player repaints.

Output gain is zero during capture while the analyzer reads pre-gain audio.
The film uses the clean stereo master at −5 dB. Native visualization
takes were recorded separately. No account data, imported library, third-party
skin, external preset, cover art or desktop footage appears in the film.

## Making another take

Use Python 3 with NumPy, FFmpeg with libmp3lame, libx264 and drawtext,
Node.js and the [Windows build prerequisites](../../docs/public-source.md).
Run from the repository root in PowerShell. Use a fresh directory for each
take. Keep the player profile separate from regular playback.

```powershell
$take = Join-Path $PWD 'build/demo-take'
New-Item -ItemType Directory -Path $take -ErrorAction Stop
Copy-Item 'extras/night-shift/CrossAmp - Night Shift.wsz' "$take/Night Shift.wsz"
Push-Location $take
python ../../extras/showcase/overdrive.py
foreach ($mix in 'Overdrive','Club Dub','Night Bass','Drum Track') {
    ffmpeg -i "$mix.wav" -codec:a libmp3lame -b:a 256k -map_metadata -1 "$mix.mp3"
}
Pop-Location
flutter build windows --release --no-pub -t tool/showcase_capture.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$take/profile"
Start-Process build/windows/x64/runner/Release/cross_amp.exe -Wait
Get-Item "$take/frames.json" -ErrorAction Stop
flutter build windows --release --no-pub
```

The [test entry point](../../tool/showcase_capture.dart) records each
playing state with its time, playback position, docking step and panel bounds. It writes
`error.txt` if capture fails. Restore the normal entry point with the last
build command even if a take fails.

### Homepage still

For the still, follow the recording steps above in a fresh directory.
Run `python ../../extras/showcase/overdrive.py --still` and encode all
thirteen generated WAVs as MP3s using the same options. The extra tracks
are stem mixes for the longer list. The original film uses four tracks.
Start the capture build with `-ArgumentList '--still'` and check for
`main.png`, `equalizer.png` and `playlist.png` instead of `frames.json`.
The tool checks the live Windows geometry before recording. Restore the
normal Windows build, then join the PNGs at their original positions.

```powershell
Push-Location $take
ffmpeg -i main.png -i equalizer.png -i playlist.png -filter_complex "[0:v][1:v]vstack=inputs=2[left];[left][2:v]hstack=inputs=2" -frames:v 1 windows-player.png
Pop-Location
```

### Visualization takes and film edit

For the visualization takes, the Windows renderer received 48 kHz stereo
float PCM decoded from the WAV via FFmpeg. The recording harness used the
[renderer IPC](../../windows/runner/visualization_ipc.h) to load each file,
wait for rendering and active audio, and capture the framebuffer to BMP.
The edition in this repository uses 110 Halo Drift and 131 Silkwave source
frames, sampled at the nearest timestamp for the 25 fps cut. The
[renderer](../../windows/runner/visualization_renderer.cpp) handles the
preset, audio analysis and rendering. Capture timing varies with hardware.

[assemble.mjs](assemble.mjs) accepts a panel take, a directory of native
frame captures, the stereo WAV and a fresh output directory. The working
captures are local intermediate files. Each renderer subdirectory
(`Halo Drift`, `Silkwave`) contains BMPs and a `capture.json` with the renderer
exit `code`, `final.error`, `final.pcmFrames` and a `frames` array of
`{file, elapsed, rms}` records. Elapsed seconds include a 0.2 s lead-in.
The editor creates its own backgrounds, uses the original
[mark](../../assets/branding/crossamp-mark.png) and renders titles with the
Windows system typeface. No font files are distributed.

```powershell
node extras/showcase/assemble.mjs $take build/demo-visuals "$take/Overdrive.wav" build/demo-cut
```

The original music, graphics, Halo Drift and Silkwave presets and demo media
are © 2026 VargaJoe under the [artwork license](../../licenses/CrossAmp-artwork.txt).
The [code license](../../LICENSE) covers the editing scripts.
See [media provenance](../../website/media/README.md) for final hashes and
the scope of the Android sample view.
