<p align="center">
  <img src="assets/branding/crossamp-mark.png" width="88" alt="CrossAmp">
</p>

# CrossAmp

**A classic music player for Windows and Android.** Open your local music,
bring a favourite `.wsz` skin, or tune in to internet radio. On Windows,
arrange the player, equalizer and playlist as separate windows. On Android,
switch between them from one row of controls.

[Download the beta](https://crossamp.vargajoe.eu/) · [Magyar oldal](https://crossamp.vargajoe.hu/) · [Build from source](docs/public-source.md) · [Project history](HISTORY.md)

Development began on **29 June 2026**. The first public beta shipped on
**25 October 2026**.

<table>
  <tr>
    <th>Windows · Radio and queue</th>
    <th>Android · Player, EQ and playlist</th>
  </tr>
  <tr>
    <td width="59%">
      <img src="docs/screenshots/windows-radio.png" alt="Windows Radio center with a station search and favourite controls">
      <br>
      <img src="docs/screenshots/windows-queue.png" alt="Windows queue with a search field and the current track highlighted">
    </td>
    <td width="41%">
      <img src="docs/screenshots/android-player.png" alt="Android player with nine navigation buttons, ten-band equalizer and playlist">
    </td>
  </tr>
</table>

*Flutter views from this source tree, rendered with sample tracks and stations.*

## What you can do

- **Play your collection.** Index music folders, search by artist or album,
  create playlists and reorder the queue. MP3, FLAC, WAV and Ogg Vorbis are
  among the supported local formats.
- **Listen live.** Browse Radio Browser, save favourite stations or add a
  direct HTTP, HTTPS, ICY or HLS audio stream.
- **Shape the sound and look.** Adjust the ten-band equalizer, choose
  playback transitions, import classic WSZ skins and use MilkDrop presets
  with projectM. Modern WAL skins are unsupported.
- **Sing along.** Import LRC or plain lyrics, or preview a result from
  LRCLIB and choose what to save. Windows offers a separate stage window.
- **Switch devices.** Pair players on a local network to transfer playback.

## Working with the source

Flutter provides the interface. The Rust workspace contains the audio and
skin engines. The [build guide](docs/public-source.md) covers Windows x64,
Android ARM64, the native dependencies and the generated licence notices.
The [Linux local beta](docs/public-source.md#linux-local-beta) is available
to build and test from source on Debian 12 amd64.

[Contributing](CONTRIBUTING.md) · [Reporting a security issue](SECURITY.md) · [Licences and attribution](NOTICE.md)

## License

Copyright © 2026 VargaJoe. The [CrossAmp Code License 1.0](LICENSE) permits
use and modification. Distribution must be free, include the matching source
with all changes under the same license, and preserve notices. Integrated
monetization such as embedded ads is prohibited.

The [artwork, skins and visualizations license](licenses/CrossAmp-artwork.txt)
allows personal use and modification. Redistribution requires permission
except for complete, unmodified official releases shared free of charge
with notices and materials intact. Third-party components and earlier
releases retain their own terms. CrossAmp is independent of Winamp.
