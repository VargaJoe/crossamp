#!/usr/bin/env bash
# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
#
# Build the same verified projectM sources as the other desktop target.
set -euo pipefail
cd "$(dirname "$0")/../.."

PYTHONPATH=tests python3 - <<'PY'
import setup_visualization_backend as backend

backend.ROOT.mkdir(parents=True, exist_ok=True)
backend.source_archive(*backend.SOURCES[0], extract=False)
backend.expected_source_hash()
backend.strict_source()
PY

out="$PWD/build/projectm-4.1.8/linux"
cmake -G Ninja -S build/projectm-4.1.8/no-pvr-v1 -B "$out" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$out/install" \
    -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=ON \
    -DENABLE_PLAYLIST=OFF -DENABLE_SDL_UI=OFF -DENABLE_CXX_INTERFACE=OFF \
    -DENABLE_SYSTEM_GLM=OFF -DENABLE_SYSTEM_PROJECTM_EVAL=OFF \
    -DENABLE_BOOST_FILESYSTEM=OFF -DENABLE_GLES=OFF -DBUILD_TESTING=OFF \
    -DBUILD_DOCS=OFF -DGLEW_USE_STATIC_LIBS=OFF -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON
cmake --build "$out" --target install --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
