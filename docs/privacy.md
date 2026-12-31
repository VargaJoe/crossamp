# Privacy and local data

CrossAmp plays local files and user-selected HTTP/HTTPS media on Windows and
Android, including supported ICY radio and HLS audio. This document describes the
implementation prepared for **0.1.0-rc.3+16**; older frozen beta packages retain
their earlier capabilities. The application does not implement an
account service or a hosted music library. Its playback and projectM visualizations
run locally. No telemetry or analytics service
is configured in the current application code.

## Website and download hosting

The public beta website is served by Netlify at
[crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/).
The static site adds no analytics, advertising, accounts, contact forms or
tracking cookies. Netlify may process network/request data for delivery and
security under its [privacy policy](https://www.netlify.com/privacy/).
The three application download links open MEGA only when selected; the website
does not fetch those pages in the background. Required dependency-only source
and license materials have a separate legal-page link; the private CrossAmp
application repository is not a website download. MEGA applies its own
[privacy policy](https://mega.io/privacy) and transfer limits. No fixed provider
log-retention period is asserted here. The site collects no diagnostic reports.
Optional feedback is sent directly to the person who invited the tester; review
logs/screenshots before sharing them. See [the beta guide](beta-testing.md).

## Data kept on the device

Saved state includes the queue, selected source references, player preferences,
equalizer settings and visualization choices. Imported skins, presets and textures
are read or copied into application-managed local storage. Local paths, selected
document names and saved stream URLs can identify personal content;
treat exported playlists, state files and diagnostic logs accordingly. A stream
URL's query parameters may contain access tokens even when it has no username or
password field.

The [Radio center](radio-center.md) keeps favorites, manual station
names/URLs/logo URLs and up to 50 recent distinct stations in local `radio.json`.
Explicit searches send filters and a CrossAmp User-Agent to a discovered Radio
Browser mirror over HTTPS. Displaying a logo fetches it from its image provider.
No votes, click counts or station edits are submitted. Favorites/history are not
uploaded to the catalog.

The [Media library](media-library.md) keeps selected folder/SAF root
references, document identities, tags, local artwork caches, favorites and saved
playlists in app storage. Windows reads the selected root folders. Android keeps
persisted read grants for selected provider folders and copies selected tracks
into durable app-private storage only when they are queued. Removing a source
preserves unavailable list references and existing queue copies; it never deletes
the original music. The catalog, favorites and lists are not uploaded. A remote
or cloud document provider can access its own network when asked to read a file.

[Collection tools](collection-tools.md) keep ratings, listening statistics,
history, smart-list rules and relink references in the local library. These are
not uploaded to a catalog or account service. Rating a track does not edit its
media file. **Save tags to file** explicitly writes the selected source's tags
or embedded cover; Android provider writes use a separately requested write
grant. Use disposable media copies when testing that action.

[Karaoke](karaoke-k1.md) stores imported or accepted lyrics, provenance and
recording-specific corrections in app-private storage for offline use. Saved
lyrics are associated with the selected recording's identity; preparing or
importing lyrics does not upload its audio. Source paths, lyric text and song
metadata can still be personal when included in a diagnostic report.

Android file selection uses the system document picker and grants read access to
the selected documents or folder. Supported selected files are copied into
app-private managed storage for later playback/import; the originals remain with
their provider. The application does not require broad access to every file on
the phone for that workflow. Playback notifications and foreground-service
permissions support ongoing audio playback.
Operating-system backup, document-provider synchronization and other platform
services are governed by their own settings. A local application does not imply
that those services are disabled.

The visible System Logs are bounded diagnostics held in memory for the current
session. Filesystem names, URLs, preset names and error details can still be
personal. Review diagnostics before
sharing them with maintainers or placing them in issue reports.

## Network activity

The [Device link](device-link.md) listens only after explicit enablement
on a selected private IPv4 interface. Pairing uses a short-lived private invitation
and host approval. Fresh session keys authenticate and encrypt commands and media.
Optional Android QR scanning uses the camera locally. While an invitation is live,
Show nearby may advertise its public ID, expiry and port by private LAN multicast.
Find nearby listens for 12 seconds. The private key is never broadcast.

Windows and Android can optionally remember a peer. CrossAmp protects the name,
address, ports, role, permissions, reconnect preference and a dedicated reconnect
secret with Windows DPAPI or Android Keystore. Forget removes the local record.
Automatic reconnection requires explicit opt-in and an enabled listener.
Library sharing must be enabled again after reconnecting.
Control, receive and explicit-file-sharing permissions are visible and revocable.
Every incoming transfer asks for approval. Selected queue files/stream URLs and
metadata are shared with that peer; arbitrary folders/SAF roots and local paths
are not exposed. Verified received copies persist in the local `device-inbox` so
saved playlists remain usable after disconnect. No account, cloud relay or
automatic listener or firewall configuration is added.

When a remote source is played, the selected server receives network requests and
can observe the client's network address and request details. HLS playback can
also request playlists, media segments and keys from hosts referenced by the
playlist. Redirects can reach another host. On Windows, CrossAmp's validated
transport and FFmpeg decoder communicate through a tokenized loopback route on
the same device;
this route does not replace the upstream provider's privacy policy.
Android uses the platform HTTP/TLS stack through Media3 for those requests,
including optional HEAD requests to identify extensionless HLS sources.

Optional **Search LRCLIB** sends the edited artist/title or other entered text
query to the fixed LRCLIB HTTPS service only when **Search** is pressed. Opening
the dialog, typing, ordinary playback and stage following send no automatic
lyric searches. Search downloads the bounded result records and their lyrics;
preview and saving reuse those returned bytes. No audio, local file paths,
library scan or account data is uploaded to LRCLIB. Accepted lyrics remain local.
LRCLIB and Radio Browser operators and station/logo/stream providers can process
their own request data; this application does not establish their log retention,
availability or redistribution terms.

HTTP sources may use cleartext transport. HTTPS protects transport to the provider,
but does not hide the request from that provider. User-supplied sources and linked
web pages have their own privacy practices.

The licence inventory reads local dependency/build metadata and cached notices.
It performs no downloads. Generated public artifacts must contain source URLs and
repository-relative paths, never personal cache roots, imported music libraries,
stream secrets, signing keys or user state.

## Removal and sharing

Removing an item from a queue does not delete its original media file. Removing
application-managed imports or clearing app data can remove local copies and saved
preferences. Uninstalling a user-signed Android relinking build can erase app-private
state; preserve wanted playlists/imports before replacement testing.

Release packages must be staged from declared application/build assets. Exclude
developer sample directories, local user imports, state, logs and signing material.
This document describes the current implementation; revisit it when adding
telemetry, cloud synchronization, accounts or new providers. See
[release licences](release-licenses.md) and
[source/relinking](release-source-relinking.md).
