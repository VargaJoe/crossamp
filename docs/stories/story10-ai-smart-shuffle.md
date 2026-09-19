# Story 10 – AI Smart Shuffle

**Phase:** 3 – AI & Mobile Port  
**Status:** Not started
**Priority:** Low  
**Depends on:** Story 05, Story 09

---

## User Story
> As a user, I want an AI-generated "Smart Shuffle" based on my listening habits and mood so that the next track always feels like a good choice.

---

## Verified state — 2026-09-19

**Implemented:** Ordinary random shuffle exists.

**Remaining / scope:** AI selection, feature extraction, embeddings, mood input and evaluation are not implemented. Random shuffle does not complete this story.

**Evidence:** `lib/services/player_controller.dart`, `native/ai_engine/src/lib.rs`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. A **Smart Shuffle** toggle is available in the playlist window (distinct from random shuffle).
2. When enabled, the next track is selected by the AI model rather than randomly.
3. The model considers:
   - **Listening history**: tracks played recently are down-weighted.
   - **Skip history**: skipped tracks are penalized.
   - **Time of day / session length**: gentler tracks late at night (optional heuristic).
4. The AI runs fully **offline** (local LLM / embedding model, no cloud).
5. Recommendations feel meaningfully different from random after 20+ plays.
6. Smart Shuffle works with both local library and streaming tracks (streaming: metadata only).
7. The user can provide a **mood prompt** (text) to bias the recommendation (e.g., "energetic").

---

## Technical Notes

### Approach: Embedding-Based Similarity
- Use a lightweight **music embedding model** (MusicBrainz AcousticBrainz-style or a compressed sentence transformer for metadata).
- Each track gets a feature vector from: genre tags (ID3), BPM (estimated), energy level (from audio analysis).
- At recommendation time, compute cosine similarity to recent play history centroid; pick highest-scoring unplayed track.

### Mood Prompt
- Embed the mood text using a **tiny ONNX sentence transformer** (e.g., `all-MiniLM-L6-v2`, ~25 MB).
- Blend the mood embedding with the history centroid: `recommendation_vec = 0.6 * history + 0.4 * mood`.

### Rust: `ai_engine` crate (extension of Story 09)
```rust
pub fn smart_shuffle_next(history: Vec<String>, mood: Option<String>) -> String; // returns next track path
pub fn smart_shuffle_update_history(played_path: String, was_skipped: bool);
```

### Flutter Side
- `SmartShuffleService` wraps bridge calls.
- Mood prompt input: a text field that appears on long-press of the Smart Shuffle button.
- Show a subtle "AI Pick" badge on the now-playing track when Smart Shuffle is active.

---

## Tasks

- [ ] 10.1: Research & select ONNX embedding model (< 50 MB)
- [ ] 10.2: Rust: track feature extraction (BPM, energy)
- [ ] 10.3: Rust: cosine similarity ranking
- [ ] 10.4: Rust: mood text embedding (sentence transformer)
- [ ] 10.5: Rust: history and skip tracking
- [ ] 10.6: Flutter: `SmartShuffleService`
- [ ] 10.7: Flutter: Smart Shuffle toggle + mood prompt UI
- [ ] 10.8: Flutter: "AI Pick" badge on now-playing
- [ ] 10.9: Subjective evaluation with 50+ tracks

---

## Definition of Done
Smart Shuffle selects tracks that feel contextually related after 20+ plays; mood prompt influences selection; all processing is local; toggle switches cleanly between Smart Shuffle and normal playback modes.
