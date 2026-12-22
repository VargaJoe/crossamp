#!/usr/bin/env bash
# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
#
# From the repository root, after bash tools/linux/build.sh:
#   bash tools/linux/package-deb.sh
# Add --experimental-release for the Debian 12 amd64 release candidate.
# Check the resulting package and matching source materials before publication.
set -euo pipefail
export LC_ALL=C
umask 022

out=build/linux
bundle=$out/x64/release/bundle
app_id=app.crossamp.player

fail() {
  echo "package-deb: $*" >&2
  exit 1
}

for tool in dpkg-deb readelf python3; do
  command -v "$tool" >/dev/null || fail "Missing $tool (install dpkg, binutils and python3)."
done

# Keep prereleases older than the corresponding stable version and local
# builds older than their upstream version, retaining Flutter's build number.
upstream=$(awk '/^version:/ { sub(/\r$/, ""); print $2 }' pubspec.yaml)
[[ $upstream =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-([0-9A-Za-z.]+))?(\+[0-9]+)?$ ]] ||
  fail "Unsupported pubspec.yaml version: $upstream"
base=${BASH_REMATCH[1]}${BASH_REMATCH[3]:+~${BASH_REMATCH[3]}}
build=${BASH_REMATCH[4]}
case "${1-}:$#" in
  :0)
    version=${base}~localbeta${build}
    deb=crossamp_${version}_amd64.deb
    label='local Linux beta'
    menu_label='local beta'
    maintainer='CrossAmp local build <builder@localhost>'
    summary='Local test build'
    source_note='Keep any local changes together with that checkout.'
    ;;
  --experimental-release:1)
    [[ $upstream =~ ^[0-9]+\.[0-9]+\.[0-9]+-rc\.[0-9]+\+[0-9]+$ ]] ||
      fail "Expected an RC version with a build number."
    version=${base}${build}
    deb=CrossAmp-${upstream%+*}-linux-amd64.deb
    label='experimental Linux beta'
    menu_label='experimental beta'
    maintainer='VargaJoe <17780970+VargaJoe@users.noreply.github.com>'
    summary='Experimental Linux build'
    source_note='See CrossAmp-source.zip and the Linux dependency materials alongside this release.'
    ;;
  *) fail "Usage: bash tools/linux/package-deb.sh [--experimental-release]" ;;
esac

[[ -x $bundle/cross_amp ]] || fail "Run bash tools/linux/build.sh first."
special=$(find "$bundle" ! -type d ! -type f -print -quit)
[[ -z $special ]] || fail "Unexpected symlink or special file: $special"
for file in cross_amp crossamp_visualizer lib/libprojectM-4.so.4 \
            lib/{libapp,libflutter_linux_gtk,librust_lib_cross_amp}.so \
            data/icudtl.dat data/flutter_assets/{LICENSE,licenses/CrossAmp-artwork.txt} \
            data/flutter_assets/assets/release-notices/{THIRD_PARTY_NOTICES,LICENSE_TEXTS}.txt; do
  [[ -s $bundle/$file ]] || fail "Incomplete release bundle: missing or empty $file"
done
# Reject a stale Flutter bundle, a different platform's notices or a local
# build that still points to a published release's source archive.
revision=$(PYTHONPATH=tools python3 - "$bundle/data/flutter_assets" <<'PY'
import json
from pathlib import Path
import re
import subprocess
import sys
from release_inventory import (APPLICATION_LICENSE, ARTWORK_LICENSE, ARTWORK_PATH,
                               application_source, checked_license)

assets = Path(sys.argv[1])
audit = json.loads(Path("build/linux/notices/source-obligations.json").read_text(encoding="utf-8"))
revision = (subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
            if Path(".git").exists() else Path("SOURCE_REVISION").read_text(encoding="ascii").strip())
if (not re.fullmatch(r"[a-f0-9]{40}", revision) or audit["commit"] != revision
        or audit["platforms"] != ["linux"]):
    sys.exit("Run bash tools/linux/build.sh for this Linux checkout first.")
notices = assets / "assets/release-notices"
index = (notices / "THIRD_PARTY_NOTICES.txt").read_text(encoding="utf-8")
texts = (notices / "LICENSE_TEXTS.txt").read_bytes()
for path, identifier in (("LICENSE", APPLICATION_LICENSE), (ARTWORK_PATH, ARTWORK_LICENSE)):
    expected = checked_license(Path.cwd(), path)
    if (assets / path).read_bytes() != expected or expected not in texts or identifier not in index:
        sys.exit(f"Missing or stale Linux license: {path}")
if application_source(["linux"], revision) not in index:
    sys.exit("Linux source reference does not match the current build.")
print(revision)
PY
)
readelf -h "$bundle/cross_amp" | grep -E 'Machine:.*X86-64' >/dev/null ||
  fail "Expected an amd64 ELF executable."
readelf -d "$bundle/cross_amp" | grep -F '$ORIGIN/lib' >/dev/null ||
  fail "Missing relative library search path in cross_amp."

# Stage privately, then replace the output only after dpkg-deb succeeds.
stage=$(mktemp -d "$out/.crossamp.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
root=$stage/root
app=$root/usr/lib/crossamp
doc=$root/usr/share/doc/crossamp
desktop=$root/usr/share/applications/$app_id.desktop
install -d "$root/DEBIAN" "$app" "$doc" "$root/usr/bin" "$(dirname "$desktop")"
cp -R "$bundle/lib" "$bundle/data" "$app/"
if [[ ${1-} == --experimental-release ]]; then
  python3 - "$app/data/flutter_assets/assets/release-notices/THIRD_PARTY_NOTICES.txt" "$revision" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
for original, replacement in [
    ("Local Linux build based on https://github.com/VargaJoe/crossamp/tree/" + sys.argv[2],
     "Experimental Linux beta. Source: CrossAmp-source.zip, revision " + sys.argv[2]),
    ("Local dependency inventory.", "See the Linux dependency materials alongside this release."),
]:
    if text.count(original) != 1:
        sys.exit("Unexpected Linux notice format")
    text = text.replace(original, replacement)
path.write_text(text, encoding="utf-8")
PY
fi
find "$app" -type d -exec chmod 0755 {} +
find "$app" -type f -exec chmod 0644 {} +
install -m 0755 "$bundle/cross_amp" "$app/cross_amp"
install -m 0755 "$bundle/crossamp_visualizer" "$app/crossamp_visualizer"

# Start the real binary so the dynamic loader and Dart resolve the same
# bundle directory. Leave the working directory and user profile untouched.
cat > "$root/usr/bin/crossamp" <<'EOF'
#!/bin/sh
exec /usr/lib/crossamp/cross_amp "$@"
EOF
chmod 0755 "$root/usr/bin/crossamp"

install -Dm0644 assets/branding/crossamp-mark.png \
  "$root/usr/share/icons/hicolor/512x512/apps/$app_id.png"
cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=CrossAmp ($menu_label)
GenericName=Music Player
Exec=/usr/bin/crossamp
Icon=$app_id
StartupWMClass=$app_id
Terminal=false
Categories=AudioVideo;Audio;Player;
EOF
if command -v desktop-file-validate >/dev/null; then
  desktop-file-validate "$desktop"
fi

# Keep the original notice and its relative license links together.
install -m 0644 NOTICE.md LICENSE "$doc/"
install -Dm0644 licenses/CrossAmp-artwork.txt "$doc/licenses/CrossAmp-artwork.txt"
cat > "$doc/copyright" <<EOF
CrossAmp $upstream ($label)
Source checkout: https://github.com/VargaJoe/crossamp/tree/$revision
$source_note
The published release archives described in NOTICE.md cover published builds.
Third-party licenses and notices are available in About and under
/usr/lib/crossamp/data/flutter_assets/assets/release-notices/.

Application code: LicenseRef-CrossAmp-1.0
EOF
cat LICENSE >> "$doc/copyright"
printf '\nArtwork, skins and visualizations: LicenseRef-CrossAmp-Artwork-1.0\n' >> "$doc/copyright"
cat licenses/CrossAmp-artwork.txt >> "$doc/copyright"
cat > "$root/DEBIAN/control" <<EOF
Package: crossamp
Version: $version
Architecture: amd64
Section: non-free/sound
Priority: optional
Maintainer: $maintainer
Homepage: https://crossamp.vargajoe.eu/
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Depends: libc6 (>= 2.36), libgcc-s1, libstdc++6, libgtk-3-0, libglib2.0-0,
 libx11-6, libegl1, libgl1, libglu1-mesa, libglew2.2, libepoxy0, libasound2, ca-certificates,
 zenity | kdialog, ffmpeg
Recommends: libasound2-plugins, libgl1-mesa-dri
Description: CrossAmp music player ($label)
 $summary for Debian 12 amd64 from CrossAmp $upstream.
 Code: LicenseRef-CrossAmp-1.0.
 Artwork, skins and visualizations: LicenseRef-CrossAmp-Artwork-1.0.
 Source checkout: https://github.com/VargaJoe/crossamp/tree/$revision
EOF
dpkg-deb --build --root-owner-group "$root" "$stage/$deb"
mv -fT "$stage/$deb" "$out/$deb"
echo "Built $out/$deb"
