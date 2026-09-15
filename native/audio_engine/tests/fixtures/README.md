# Generated audio fixtures

These four 250 ms, stereo, 440 Hz sine tones are generated test data, with no downloaded media. They cover native PCM WAV, MP3, FLAC, and OGG Vorbis decoding and seeking. Total fixture size is approximately 62 KiB.

Regenerate from the repository root with FFmpeg:

```powershell
ffmpeg -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=0.25' -ac 2 -c:a pcm_s16le -y native/audio_engine/tests/fixtures/tone.wav
ffmpeg -i native/audio_engine/tests/fixtures/tone.wav -c:a libmp3lame -b:a 64k -map_metadata -1 -y native/audio_engine/tests/fixtures/tone.mp3
ffmpeg -i native/audio_engine/tests/fixtures/tone.wav -c:a flac -map_metadata -1 -y native/audio_engine/tests/fixtures/tone.flac
ffmpeg -i native/audio_engine/tests/fixtures/tone.wav -c:a libvorbis -q:a 2 -map_metadata -1 -y native/audio_engine/tests/fixtures/tone.ogg
```

The normal test suite requires no audio device. To exercise the actual default device with muted playback:

```powershell
cargo test --manifest-path native/Cargo.toml -p rust_lib_cross_amp native_device_load_seek_stop_and_eof_round_trip -- --ignored
```
