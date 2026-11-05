The `offset-positive-advances.lrc` fixture documents K1's imported LRC offset
convention. A positive `offset` advances lyrics: `cue.timeMs = timestampMs -
offsetMs`. Its expected cue times are -300, 500, and 1500 ms. Negative normalized
cue times are retained, allowing the first cue to be visible at playback start.
The separate per-recording user delay is positive-delays and never edits the
accepted original. Timing is line-level; no word timing is inferred.
