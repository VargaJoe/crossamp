# Story 08 – Streaming Service Integration

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Not started
**Priority:** Medium  
**Depends on:** Story 05

---

## User Story
> As a user, I want to connect my YouTube Music or Spotify account so that I can play streams directly within the CrossAmp skin alongside my local library.

---

## Verified state — 2026-09-30

**Implemented:** No account-based streaming service implementation exists. The separate [remote media source increment](../remote-media-sources.md) supplies typed mixed queues and actual HTTP/HTTPS, ICY and HLS playback. It does not implement the OAuth/provider criteria below.

**Remaining / scope:** OAuth, provider-specific playback feasibility, queue integration and token storage remain future work. Technical notes below are proposals requiring revalidation before implementation.

**Evidence:** `pubspec.yaml`, `lib/services/`, `native/audio_engine/src/`. See [roadmap](../implementation-tasks.md), [recovery validation](../classic-player-recovery.md) and [spectrum validation](../spectrum-analyzer.md).

Acceptance criteria below retain the original target; a working Windows core does not imply every criterion/platform is complete. Technical notes are the original proposal where the current implementation above differs.

## Acceptance Criteria
1. User can authenticate with **Spotify** via OAuth 2.0 PKCE flow (browser redirect).
2. User can authenticate with **YouTube Music** via OAuth 2.0 (Google Sign-In).
3. After login, the user's Spotify/YTM **playlists and liked songs** appear in the playlist window under a dedicated "Streaming" section.
4. Selecting a streaming track starts playback within the CrossAmp UI (no browser required after auth).
5. Stream metadata (title, artist, album art) is shown in the skin UI.
6. Local and streaming tracks can coexist in the same playlist queue.
7. If the user is offline or the token expires, a clear error message is displayed; local playback is unaffected.
8. Access tokens are stored securely (OS keychain / flutter_secure_storage).

---

## Technical Notes

### Authentication
- Use `flutter_secure_storage` for token persistence (never store tokens in plain SharedPreferences).
- OAuth PKCE flow: launch browser via `url_launcher`, handle redirect via a custom URI scheme (`crossamp://auth/callback`).
- Register the custom URI scheme in `AndroidManifest.xml`, `windows/runner/`, and `linux/` app config.

### Spotify Integration
- API: [Spotify Web API](https://developer.spotify.com/documentation/web-api)
- Playback: Spotify Connect / Spotify Web Playback SDK (requires Spotify Premium).
- Alternative for non-Premium: link to Spotify app via deep link (reduced feature set).
- Fetch playlists: `GET /me/playlists`, tracks: `GET /playlists/{id}/tracks`.
- Audio stream: handled by Spotify SDK internally; CrossAmp controls playback via SDK commands.

### YouTube Music Integration
The original proposal paired YouTube Data API metadata with `yt-dlp` stream
extraction. It was flagged in [the historical provider audit](../validation-2026-09-14-hu.md#p2--a-streamingterv-nem-validált-lejátszási-architektúra)
and is not an accepted playback implementation plan. Provider-supported playback,
platform feasibility and applicable terms must be revalidated before this story
is authorized for implementation.

### Flutter: `StreamingService`
```dart
abstract class StreamingService {
  Future<void> authenticate();
  Future<List<Playlist>> getPlaylists();
  Future<List<TrackInfo>> getPlaylistTracks(String playlistId);
  Future<void> playTrack(TrackInfo track);
}
```
Concrete implementations: `SpotifyService`, `YouTubeMusicService`.

---

## Tasks

- [ ] 8.1: Register OAuth apps (Spotify + Google Console)
- [ ] 8.2: Custom URI scheme on all platforms
- [ ] 8.3: `SpotifyService` (PKCE auth + playlist fetch)
- [ ] 8.4: `YouTubeMusicService` (OAuth + stream URL)
- [ ] 8.5: `flutter_secure_storage` for token storage
- [ ] 8.6: Extend `PlaylistWindow` with Streaming section
- [ ] 8.7: Show streaming metadata in skin UI
- [ ] 8.8: Offline / token-expired error handling

---

## Definition of Done
User can log in to Spotify and/or YTM; streaming playlists are visible; tracks play via the skin UI; tokens are stored securely; offline gracefully degrades.
