#!/usr/bin/env bash
# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
#
# Exercise the normal release executable with a private X11 display, home,
# D-Bus session and PulseAudio server. Never address a user's audio device.
set -euo pipefail
cd "$(dirname "$0")/../.."
binary=$(realpath "${1:-build/linux/x64/release/bundle/cross_amp}")
test -x "$binary"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export HOME=$scratch XDG_DATA_HOME=$scratch/data XDG_CONFIG_HOME=$scratch/config
export XDG_CACHE_HOME=$scratch/cache XDG_RUNTIME_DIR=$scratch/run
mkdir -m 700 "$XDG_RUNTIME_DIR"
unset PULSE_SERVER PULSE_SINK PULSE_SOURCE WAYLAND_DISPLAY
export GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1
echo 'pcm.!default { type pulse }' > "$HOME/.asoundrc"
export PULSE_RUNTIME_PATH=$scratch/pulse
mkdir -m 700 "$PULSE_RUNTIME_PATH"
dbus-run-session -- xvfb-run -a -s '-screen 0 1600x1200x24 -nolisten tcp' bash -eu -c '
  pulseaudio -n --daemonize=yes --exit-idle-time=-1 \
    -L module-native-protocol-unix \
    -L "module-null-sink sink_name=crossamp_test rate=48000"
  export PULSE_SERVER=unix:$PULSE_RUNTIME_PATH/native
  trap "pactl exit || true" EXIT
  openbox > "$HOME/openbox.log" 2>&1 &
  python3 -u tools/linux/smoke.py "$1"
' bash "$binary"
