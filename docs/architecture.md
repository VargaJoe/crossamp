# CrossAmp – Architecture Overview

## Vision
CrossAmp is a Winamp clone whose distinguishing goal is cross-platform use of
the same original `.wsz` skin graphics/controls and `.milk` presets/textures.
Windows is the qualified baseline; Android has bounded historical device proof
and a separate partial [release preparation](release-readiness.md). Linux and iPhone
are future architectural targets. AI and provider integrations remain separate
future stories, not implemented product promises.

---

## Tech Stack

| Layer | Technology | Purpose |
|---|---|---|
| UI / Frontend | Flutter | Cross-platform pixel-perfect GUI |
| Audio Engine | Rust, Rodio/CPAL, Symphonia | Local decoding, output, EQ and transitions |
| Flutter ↔ Rust Bridge | `flutter_rust_bridge`, JSON snapshots | Shared queue and native audio state |
| Native visualizations | Strict projectM 4.1.8, decoded PCM C ABI | Windows WGL; Android EGL/GLES adapter, device qualification pending |
| Remote decoding | Windows: Rust HTTP ingress + FFmpeg; Android: Media3/MediaCodec PCM adapter | One Rust output/EQ/spectrum/projectM chain |
| AI / provider APIs | Future stories | No current voice, recommendations or provider account integration claim |

---

## High-Level Module Breakdown

```
crossamp/
├── lib/                        # Flutter app (Dart)
│   ├── ui/skin/                # Original main/EQ/playlist panels and spectrum
│   ├── ui/mobile/              # Phone composition, focus and navigation
│   ├── services/               # PlayerController/PlayerSession, import and state
│   └── src/rust/               # Generated flutter_rust_bridge bindings
├── native/                     # Rust workspace
│   ├── audio_engine/           # Playback, metadata, EQ, transitions, PCM bridge
│   ├── skin_engine/            # .wsz parser
│   └── ai_engine/              # Compile-tested stub; no inference implementation
├── windows/                    # Desktop runner and isolated visualization host
├── android/app/src/main/       # Kotlin lifecycle/SAF/media service and EGL/JNI
├── tests/                      # Backend preparation, fixture and smoke runners
├── tools/                      # Release preparation and packaging
├── website/                    # Local HU/EN presentation and downloads
└── docs/                       # Index, handoffs, historical proof and story specs
```

---

## Development Phases

| Phase | Theme | Status |
|---|---|---|
| Phase 1 | Classic Foundation | Windows implemented; bounded qualification |
| Phase 2 | Modern Audio & Streaming | Windows increments implemented; provider work future |
| Phase 3 | AI & Mobile Port | Android local slice with bounded earlier phone proof; final candidate acceptance pending; AI future |

---

## Key Constraints
- **Karaoke source time**: [K1](karaoke-k1.md) adds one active 20 Hz owner clock,
  generation-bound display interpolation and a transient Original override;
  display engines own no audio. Lyrics/recording fingerprints live separately
  from queue occurrences and normal player/library persistence.
- **Audio thread isolation**: Rust audio engine runs in dedicated threads; never blocked by UI or AI workloads.
- **Skin pixel accuracy**: Main window is exactly 275×116 px; sprite coordinates must match original Winamp 2.x layout.
- **Portability**: Share skin parsing, panel widgets, queue/audio state and decoded PCM. Use explicit native adapters for file access, audio lifecycle and rendering.
- **Local-first AI target**: Future voice/recommendation stories require offline operation; these features are not implemented.

## Implemented remote source architecture — 2026-09-30

Local audio retains Rodio/Symphonia. Remote audio uses a Rust certificate-verifying HTTP ingress, a cancellable FFmpeg subprocess and the existing bounded PCM/EQ/spectrum/transition chain. The typed queue distinguishes local files, finite HTTP media and live streams. Live/unknown boundaries use Original; provider account integration remains future work. See [the architectural decision, qualified runtime and support matrix](remote-media-sources.md).

## Android implementation — 2026-10-10

`CrossAmpApplication` retains one Flutter engine. JNI retains an application
context before Rust/CPAL initialization. Activity recreation, panel focus and
fullscreen share the existing `PlayerSession` owner. The platform media service
supplies focus, notification and system controls. Local decoding remains
Rodio/Symphonia. Android remote media now uses the bounded audio-only
[Media3 PCM adapter](android-streaming.md); FFmpeg remains the Windows backend.

`AndroidFileAccess` uses system document/tree pickers and bounded byte-preserving
copies into app storage. Rust receives managed paths; `content://` is never
converted into a fabricated path. Original asset receipts show hashes without
private locators. Mobile composition reuses classic panel widgets with uniform
transforms and a focused 6× skin view. General navigation follows system font
scale; the original panel keeps source-pixel text geometry.

An EGL GLES3 context on one HandlerThread renders through a Flutter SurfaceTexture.
JNI consumes the bounded post-EQ/mix decoded PCM ABI. Hidden/covered/background
views disable rendering. Strict projectM source provenance is shared with
Windows; binary and runtime qualification are separate. See [Android handoff](android-phone-proof.md)
and [strict patch provenance](../tests/patches/README.md).
