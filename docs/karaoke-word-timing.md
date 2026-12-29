# Imported word timing

CrossAmp uses the same enhanced LRC reader and stage on Windows and Android.
Open a UTF-8 lyric file as usual. A timed line can contain explicit word
boundaries. For example, the following line has two marked fragments.

```text
[00:01]<00:01.200>Ősz  <00:01.500>🎵<00:02.000>
[00:02]Next
```

The line appears at 1.000 s. The stage highlights **Ősz** from 1.200 s up to
1.500 s, then **🎵** from 1.500 s up to 2.000 s. The next line has ordinary
line timing. Before the first marker and from the last marker onward, no
word is highlighted. Changing the source position also changes the highlight.

## Accepted dialect

- Use one leading square-bracket line timestamp. Use angle brackets for
  absolute source times. Both use the same minute and second syntax as
  ordinary LRC. Seconds are in the range 0–59. An optional fraction has one
  to three decimal digits after a dot or colon. For example, `<00:01.2>`,
  `<00:01:20>` and `<00:01.200>` mark the same time.
- Mark the start of **every** fragment and add an explicit final end marker.
  Each pair of consecutive markers encloses one nonblank fragment, which
  can include syllables, punctuation or multiple words. Angle brackets
  inside fragments are unsupported. Keep spaces where they belong between
  words. Outer whitespace is trimmed for display.
- Times must increase strictly. The first marker must be at or after the
  line time. The last marker must be at or before the next distinct line
  time, if any. Separate lines with the same timestamp can each have their
  own word timings, such as a lead and harmony.
- The last valid file `[offset:N]` advances all line and word boundaries by
  N milliseconds. Song delay and display calibration apply separately to
  both. Positive delays make the lyrics appear later.

## Fallback and storage

For incomplete, conflicting or out-of-order word markers, CrossAmp keeps
line timing and warns on import. It strips closed numeric time tags such as
`<00:61>` from the displayed line. Other literal text, including an unclosed
tag, can remain visible. Repeating a line with several square-bracket
timestamps also disables word timing for that line. No durations are
estimated from text, nearby lines or the recording length.

The original UTF-8 asset remains unchanged. On reload, CrossAmp parses it
again, including existing K1 imports. The existing byte, line and cue limits
apply. Plain text stays untimed.

Run `flutter test --no-pub test/karaoke_word_timing_test.dart` for the
reader, storage and stage boundary tests.
