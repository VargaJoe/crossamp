#!/usr/bin/env bash
# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
#
# Run from a clean Linux x86_64 checkout or source snapshot.
set -euo pipefail
cd "$(dirname "$0")/../.."

flutter pub get --enforce-lockfile
cargo fetch --locked --manifest-path native/Cargo.toml --target x86_64-unknown-linux-gnu
bash tools/linux/projectm.sh
python3 tools/release_inventory.py --platform linux --output build/linux/notices
python3 tools/prepare-release-notices.py build/linux/notices
flutter build linux --release --no-pub
test -s build/linux/x64/release/bundle/lib/librust_lib_cross_amp.so
