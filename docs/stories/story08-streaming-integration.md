# Story 08 – Streaming Service Integration

**Phase:** 2 – Modern Audio & Streaming  
**Status:** Not started  
**Priority:** Medium  
**Depends on:** Story 05

---

## User Story
> As a user, I want to connect my YouTube Music or Spotify account so that I can play streams directly within the CrossAmp skin alongside my local library.

---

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
- API: YouTube Data API v3 (`youtube.googleapis.com`).
- Playback: `yt-dlp` (Rust wrapper or subprocess) to resolve stream URL, then play via `audio_engine`.
- Note: YTM ToS may restrict automated stream extraction; document this limitation.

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
- [ ] Register OAuth app on Spotify Developer Dashboard and Google Console
- [ ] Set up custom URI scheme on all platforms
- [ ] Implement `SpotifyService` with PKCE auth + playlist fetch
- [ ] Implement `YouTubeMusicService` with OAuth + stream URL resolution
- [ ] Integrate `flutter_secure_storage` for token storage
- [ ] Flutter: extend `PlaylistWindow` with Streaming section
- [ ] Flutter: show streaming track metadata in skin UI
- [ ] Flutter: handle offline/token-expired error states gracefully
- [ ] Document ToS limitations in README

---

## Definition of Done
User can log in to Spotify and/or YTM; streaming playlists are visible; tracks play via the skin UI; tokens are stored securely; offline gracefully degrades.
