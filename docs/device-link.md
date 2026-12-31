# Device link

Use matching builds on the same private IPv4 network. Open **Player menu →
Device link** on both devices, select each device’s Wi-Fi or Ethernet address
and choose **Enable on this network**. Check the adapter name carefully on a PC
with virtual or VPN adapters. Linking and discovery start off.

For Windows and Android, leave **Allow incoming connections** off on Windows.
The PC opens the connection to the phone, even when the PC displays the QR
code and plays the music. No inbound TCP listener is needed on the PC.

1. On the PC, choose **Invite → Create invitation (2 minutes)**.
2. Choose **Join** on the other device. On Android, choose **Scan invitation**
   to fill the form using the camera. Scanning happens on the device. You can
   also use **Copy invitation** on the inviter and paste it privately on either
   platform, including when camera access is unavailable.
3. Choose **Controller** to control music on the other device or **Player** to
   play music on this one. Select permissions and choose **Connect and wait for
   approval**. The inviter checks the device, role and permissions before
   approving. Compare session fingerprints on both screens. Re-pair to swap roles.

**If approval does not appear.** Keep the phone on the waiting screen.
Enter the phone's displayed IPv4 address and port in the PC invitation panel
and choose **Connect to phone**. This works without multicast and still needs
the invitation and approval. Alternatively, invite on Android and paste the
full invitation into **Join** on the PC. The requesting device selects its own
role. For two PCs, enable incoming connections on just the inviting PC before
starting the link. Windows may require permission on that PC.

**Optional nearby search.** Enable **Show nearby** on the inviting device and
choose **Find nearby** on the joining device. Match the six-character label and
address, then enter the separate 43-character private key shown by the inviter.
Spaces between groups are optional. The search listens for 12 seconds. While
visible, the inviter announces a random public ID, port and expiry from the
selected address using one-hop LAN multicast (239.255.81.53, UDP 48453).
The key stays private. An outgoing-only PC can announce but does not listen
for nearby invitations.

For a PC invitation, a separate one-hop query runs while the invitation is
active (239.255.81.54, UDP 48454). Only a joining phone with the invitation
can authenticate and answer it. The desktop checks the reply before opening
the connection. The query contains neither the invitation nor the key.
Discovery stops on pairing, expiry or shutdown.

The QR code and copied invitation contain the same 256-bit secret. Keep them
out of screenshots and diagnostic reports. One request consumes the invitation,
which expires after two minutes. You can deny or cancel a request. Both devices
display approved permissions. The player menu shows the paired-device count.

## Access and network boundary

CrossAmp uses no account or cloud relay and does not change firewall rules or
set up port forwarding. If pairing times out,
check the selected addresses on both machines and whether private network
connections are allowed. Try creating the invitation on the other device.
Do not expose a port on the Internet.

- **Control** lets both devices operate the same playback on the **Player**.
  The Player's own controls stay active. On the **Controller**, choose
  **Control from main player**. The Controller pauses its own audio and shows
  the Player's state, playlist and EQ in its main window. Look for REMOTE and
  the Player's name in the title. Pause on the Player and the Controller shows
  the change on its next refresh. Press Play on the Controller to resume on
  the Player. The Player cannot control the Controller's own audio.
  **Return to local player** restores the Controller's local view without
  auto-resuming. If the connection stalls, the controller shows OFFLINE and
  ignores transport commands until the player responds. Revocation exits remote
  mode. Standard transport, finite seek, volume, balance, shuffle, repeat, EQ
  bands, preamp, reset and row jumps are available. Open **Edit remote queue**
  in Device link to move or remove tracks. EQ preset management and remote
  visualization are outside this mode.
- **Receive** allows a transfer proposal. The receiving user explicitly
  approves each offline sync and prepared handoff.
- **Share** allows reading explicitly offered files. To browse or stream, the
  player must additionally enable **Share music for this session** per peer.
  This lets that controller read the audio contents of local queue and library
  tracks, including tracks added later, until sharing is disabled or revoked.
  The peer receives opaque choices rather than a filesystem browser.
  Keep sharing off for simple remote control.

Every peer can be revoked immediately, including while pairing/transferring.
Turning linking off closes the listener and drops active session keys.
By default, pair again after restart. Windows and Android can **Remember** the
same pairing on both ends. This keeps the original role and approved permissions.
The reconnect secret is stored separately from session keys using Windows DPAPI
or Android Keystore. Enable linking on both devices, then choose **Reconnect**
on the outgoing PC, regardless of which side displayed the QR code. For a
pair of listening devices, reconnect from the original joining device.
Auto-reconnect is optional on the device that initiates the connection.
Pair again when switching an existing incoming desktop pairing to outgoing only.
No listener starts automatically. Music sharing, transfers, playback commands
and controller mode are never restored automatically. Two failed checks remove
a stale session. If the private addresses change, forget and pair again.
The device accepting the connection reuses its saved listening port. If the port is occupied,
free it or forget that pairing. Forgetting or revoking a device removes its
local grant immediately. Clear stale entries separately on an offline peer.

Keep both apps open
during transfer; an idle/background Android process may be suspended or killed.
No new background-service claim is made for an idle link.

The desktop upgrades one direct HTTP connection to a persistent, bidirectional
stream of length-prefixed messages. Both peers multiplex calls and responses
on this connection, including control, heartbeat, streaming, sync and handoff.
A lost stream invalidates the session. Two listening devices can still use
individual HTTP requests. Both transports carry ChaCha20-Poly1305
authenticated ciphertext for commands and media. The vetted `cryptography` package provides the
[AEAD primitive](https://pub.dev/documentation/cryptography/latest/cryptography/Chacha20-class.html).
Packets bind direction/path/request IDs; replies correlate to the exact request.
The finite replay set never evicts accepted request IDs. Mutation requests are
never automatically retried after timeout. The client pins outgoing sockets to
the selected local address and ignores proxies and redirects. A duplex session
accepts messages only on its original connection. Only RFC1918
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

### Edit the player's queue

On the Controller, open **Edit remote queue** for a peer with Control access.
The editor shows 40 rows per page and highlights the current track. Use a
row's menu to move it up, down, to the top or end, or remove it. Each edit
checks the order of the entire queue, including repeated tracks. If someone
else changed the queue first, check the refreshed page before editing again.
Editing leaves the Controller's local queue alone. To append a track, use
**Browse shared music → Track actions → Add to remote queue**. This also
requires Share access and the Player's session sharing switch.

### Listen over the network

On the controller open **Browse shared music**, choose **Queue** or **Library**
and search by title, artist or album. Results are paged in groups of 40.
Use **Stream here** for one track, or check up to 100 tracks across pages and
choose **Stream here (count)**. **Select page** adds the visible results in
order. The Controller appends the selection in the order you checked it,
replacing earlier device streams while keeping local tracks. Playback starts
on the Controller and follows its normal queue settings. The Player's playback
is unchanged. Both apps must stay online.

The decoder requests ranges over Device Link through temporary loopback HTTP
URLs. It can buffer ahead and open the next track without copying the entire
selection first. The URLs are excluded from saved queues and playlist export.

**Continue current track here** requires both Control and sharing. Confirm
replacement of the local queue with a stream of the current file. The receiving
device checks the stream, asks the source to pause the same track, then seeks
to the confirmed position if supported. Both apps must stay online. If a
network failure occurs at departure, check both players before resuming.
Remote queue display covers up to 200 rows around the current item. Only an
active controller requests live state, once a second in addition to commands.

### Prepare before leaving

On the player choose **Sync track** or **Sync queue**. Approve on the receiver.
Only local files are eligible. This is a manual snapshot of the selection.
No folders are mirrored and no periodic background job runs. The receiver
checks existing copies by size and SHA-256, requests only missing or damaged
files and appends new rows without autoplay. Sender Pause and Seek do not
control byte progress. The byte count may stay at zero if all files are present.

Later choose **Hand off track** or **Hand off queue** and approve again.
The recipient must already have the verified files. No audio bytes are sent
during this operation. If a file is missing, sync first. File verification
still involves local reads. A URL entry in a handoff shares the original URL
including any query parameters and requires network access. Radio and live
streams reconnect at the provider. They cannot be prepared offline.

Local files are MP3, FLAC, WAV or Ogg. Android uses the existing materialized
queue file or resolves a selected library item through its existing SAF grant.
Device Link does not write to the source file.

The receiver pulls capability-addressed chunks into temporary files under its own
`device-inbox`, verifies exact byte length and SHA-256, then commits the queue.
It never interprets a sender path as a receiver path. Fresh queue occurrence
IDs preserve duplicates at handoff. Offline sync and prepared handoff omit
foreign collection IDs.
No tags, ratings, library roots, output endpoint IDs, volume/EQ preferences or
user catalog are imported from the other device.

An accepted sync appends without changing current playback. A
prepared handoff verifies the selected track or the queue first; accepting it authorizes replacing the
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
- `lib/services/device_remote.dart`: main player projection, command routing
  and active controller refresh.
- `lib/services/device_music.dart`, `device_stream.dart`, `device_catalog.dart`:
  per-peer sharing, opaque search, encrypted media reads, decoder and continuation.
- `lib/services/device_link_player.dart`: exact remote allowlist, opaque queue
  references, explicit media capabilities, verified receive and handoff lifecycle.
- `lib/services/player_session.dart`, `player_controller.dart`: all incoming
  transport commands enter the existing serialized owner; no second audio owner.
- `lib/ui/device_link_page.dart`: shared English Windows/phone pairing, access,
  approval, remote controls and transfer status.

Reproduce the protocol/bridge/widget regressions with `flutter test --no-pub
--concurrency=1 --timeout=2m test/device_link_test.dart
test/device_link_player_test.dart test/device_link_page_test.dart
test/device_link_feature_test.dart test/device_stream_test.dart
test/device_catalog_test.dart`. Set `CROSSAMP_TEST_FFMPEG=1` with FFmpeg on PATH
for the actual decoder seek check. The Windows
fixture/native AOT proof is `tests/run-device-link-smoke.ps1`; it refuses a
personal profile, uses generated/muted audio and restores the normal Release.
The Android exact-source proof runner is `tests/run-android-device-proof.ps1`.
It uses a dedicated isolated app; its audio backend and session transport are
disclosed stand-ins, while Android Dart sockets, encryption and file operations
are real. It does not prove physical Windows↔Android Wi-Fi or Rust/JNI audio.

For a manual check, pair in each direction and swap the controller role.
Check that main Play/Pause, row selection and EQ change only the player.
Verify music access is denied before sharing. Stream a file and seek, then
continue a playing source track. Repeat offline sync, check the second byte
count, hand off and disconnect. Confirm that the offline track remains playable.

### Historical M6 checks on 2026-10-28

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
