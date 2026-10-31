# Device link (M6, unreleased)

Windows and Android can pair directly on a private IPv4 LAN, control each other,
send selected queue audio, and hand playback over. Open **Player menu → Device
link**, select the local interface and explicitly enable linking on both devices.
No listener starts at application startup. No account, cloud, discovery broadcast,
relay, firewall rule or public port forwarding is configured by CrossAmp.

Create an invitation on one device, paste it into the other, choose permissions,
then approve the named device on the host. Compare the session fingerprints.
The invitation contains a 256-bit bearer secret: share it privately, never in
diagnostic reports. It expires after two minutes and is consumed by one request.
Pairing requests can be denied/cancelled. Both devices display the approved
permissions; the host can restrict the requested set. The player menu reports
whether linking is enabled and the paired-device count.

## Access and network boundary

Three permissions apply symmetrically for the current session:

- **Control**: sanitized playback/queue details, play/pause/stop/next/previous,
  finite seek, volume and an exact queue-row jump using an opaque local token.
- **Receive**: propose a queue append or handoff. Each transfer additionally
  requires explicit approval on the receiving device.
- **Share**: read temporary capabilities created only for audio explicitly sent
  from the local queue. It cannot enumerate folders, query arbitrary paths,
  fetch artwork or expose SAF document/tree locators.

Every peer can be revoked immediately, including while pairing/transferring.
Turning linking off closes the listener, clears keys and revokes all peers.
Nothing stores pairing secrets on disk or automatically restores the listener.
Pair again after process restart or disabling the connection. Keep both apps open
during transfer; an idle/background Android process may be suspended or killed.
No new background-service claim is made for an idle link.

HTTP carries ChaCha20-Poly1305 authenticated ciphertext, including media chunks,
not plaintext commands or files. The vetted `cryptography` package provides the
[AEAD primitive](https://pub.dev/documentation/cryptography/latest/cryptography/Chacha20-class.html).
Packets bind direction/path/request IDs; replies correlate to the exact request.
The finite replay set never evicts accepted request IDs. Mutation requests are
never automatically retried after timeout. The client pins outgoing sockets to
the selected listener address and ignores proxies/redirects. Callback endpoints
use the actual connecting IPv4 address and advertised listener port. Only RFC1918
and loopback IPv4 are accepted, never wildcard/public/hostname listeners or peers.
IPv6-only and NAT/relay traversal are outside this milestone.

Limits: eight peers, one pending pair/receive offer, 1 MiB encrypted wire bodies,
four requests per peer/eight globally in flight, bounded network waits, a separate
unauthenticated failure rate limit, and 8192 authenticated requests per session.
Re-pair when the request budget is exhausted. One transfer allows 1–100 entries,
at most 512 MiB/file and 1 GiB total, with 256 KiB chunks and a ten-minute expiry.
The request/session limits can also end a heavily used connection before a large
transfer; failure is visible and never silently restarts playback.

## Media, identities and handoff

Sending is explicit: **Send current track**, **Send queue**, or **Hand off
playback**. Windows reads the selected local audio. Android reads the existing
app-private queue copy materialized by its normal picker/SAF library access;
device linking requests no additional tree grant and never writes provider media.
Only MP3/FLAC/WAV/Ogg local files are transferable. Remote finite-media/live URLs
retain their validated HTTP(S) source kind. URLs and their query parameters may
be sensitive; sending explicitly shares them with the selected peer. A receiving
stream contacts its original provider using the receiving device's network.

The receiver pulls capability-addressed chunks into random files under its own
`device-inbox`, verifies exact byte length and SHA-256, then commits the queue.
It never interprets a sender path as a receiver path. Original `libraryId` travels
with each entry; fresh independent queue occurrence IDs preserve duplicates.
Foreign collection IDs are not silently mapped to unrelated local library rows.
No tags, ratings, library roots, output endpoint IDs, volume/EQ preferences or
user catalog are imported from the other device.

An accepted normal transfer appends without changing current playback. A
handoff stages the entire queue first; accepting it authorizes replacing the
receiver queue. Only after the receiver reports verified readiness does the
source pause through its existing session/controller lane and capture the actual
owner path/position/status. The receiver loads, seeks finite media where the
decoder reports duration, then starts or stays paused/stopped as requested.
Live/unknown-duration streams reconnect without a fabricated seek. EOF during
departure cancels the handoff instead of restarting a finished track at zero.
The source queue stays available and paused. Local Stop/new source intent cancels
pending receiver preparation and late native starts; revoke/timeout also gates
queued work and settles an already pending native start paused.

History records real playing intervals. A confirmed source pause closes its
listening interval as `deviceDeparture`; copying/verification/seek wait is never
listen time. The receiver begins history only on observed actual playback, and
only when its catalog recognizes the preserved library identity. History write
failure retains the existing bounded retry behavior without gating transport.

On a lost/ambiguous commit reply the source stays paused and shows an unconfirmed
transfer. Check both players before resuming: it never guesses that the receiver
failed or auto-plays both devices. A commit cannot start twice. Completed copies
are durable local media, including after disconnect or queue removal, so saved
playlist references survive. Uncommitted partial files are cleaned up on
cancel/expiry. Files which an asynchronous commit may already reference are
retained; deliberate inbox storage management is a future feature.

## Implementation and validation

- `lib/services/device_link.dart`: explicit pairing, authenticated HTTP, grants,
  replay/correlation, source-bound sockets, cancellation and revocation.
- `lib/services/device_link_player.dart`: exact remote allowlist, opaque queue
  references, explicit media capabilities, verified receive and handoff lifecycle.
- `lib/services/player_session.dart`, `player_controller.dart`: all incoming
  transport commands enter the existing serialized owner; no second audio owner.
- `lib/ui/device_link_page.dart`: shared English Windows/phone pairing, access,
  approval, remote controls and transfer status.

Reproduce the protocol/bridge/widget regressions with `flutter test --no-pub
--concurrency=1 --timeout=2m test/device_link_test.dart
test/device_link_player_test.dart test/device_link_page_test.dart`. The Windows
fixture/native AOT proof is `tests/run-device-link-smoke.ps1`; it refuses a
personal profile, uses generated/muted audio and restores the normal Release.
The Android exact-source proof runner is `tests/run-android-device-proof.ps1`.
It uses a dedicated isolated app; its audio backend and session transport are
disclosed stand-ins, while Android Dart sockets, encryption and file operations
are real. It does not prove physical Windows↔Android Wi-Fi or Rust/JNI audio.

Local results on 2026-10-28:

- **626 Flutter tests passed** serially with a two-minute per-test timeout,
  including 25 transport/security, 17 bridge/transfer/race and one responsive UI
  test. Active application/test/proof analysis is clean.
- Muted Windows Release AOT passed real FRB/Rust/shared PCM and spectrum, verified
  received bytes, duplicate queue/library IDs, remote pause/seek/play, actual
  source departure position, history, the real UI route and bidirectional revoke.
  Evidence: `build/m6-device-final-proof/report.json`. Normal Windows Release was
  rebuilt successfully afterward.
- Full production Android ARM64 debug APK built successfully.
- Seven actual Android x64 runtime checks passed in 25.384 seconds, using exact
  production source hashes for transport/controller/media bridge. Evidence:
  `build/android-device-proof/20261028-193934/result.json`. Real Android sockets,
  AEAD, file copies/hashes, duplicate IDs, append preservation, playing/paused
  handoff and local-intent/revoke cancellation passed. Audio and owner dispatch
  are disclosed test substitutes. The owned emulator was stopped afterward.
- Independent internal review cleared the implementation after fixing the
  concrete cancellation, retention, rate, identity and EOF/retry findings. Hosted
  CI is a separate fact; local tests are not a hosted-check claim.

Physical pairing on a phone/PC, Wi-Fi isolation/firewall/OEM behavior, broad
devices and long network reliability remain unrun. This isolated Android proof
does not execute the production Flutter/Rust/JNI audio path. IPv6/relay and the
professional DJ deck/crossfader/cue/headphone or synchronized clocks are outside
M6. Frozen beta packages are unchanged; no merge, release, deploy or publication
is part of this implementation.
