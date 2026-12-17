# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
#
# CrossAmp Linux x86_64 build and headless desktop tests.
FROM rust:1.96.0-bookworm

RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    clang cmake ninja-build pkg-config libgtk-3-dev libasound2-dev liblzma-dev \
    libgl1-mesa-dri libegl1 dbus-x11 xvfb xauth openbox xdotool imagemagick \
    pulseaudio pulseaudio-utils libasound2-plugins python3 zenity \
    && rm -rf /var/lib/apt/lists/*

RUN useradd --create-home builder && mkdir /work /opt/flutter && chown builder:builder /work /opt/flutter
USER builder
WORKDIR /work
ENV FLUTTER_ROOT=/opt/flutter PATH=/opt/flutter/bin:$PATH \
    CARGO_HOME=/home/builder/.cargo CI=true
RUN curl --fail --location --retry 4 -o /tmp/flutter.tar.xz \
    https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.32.1-stable.tar.xz \
    && echo "ee8701ceee151830480ec1692cf510a4101186caf6451516f78827dddb3e460f  /tmp/flutter.tar.xz" | sha256sum -c - \
    && tar xf /tmp/flutter.tar.xz -C /opt/flutter --strip-components=1 && rm /tmp/flutter.tar.xz \
    && flutter config --no-analytics --enable-linux-desktop && flutter precache --linux && cargo --version

USER root
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg desktop-file-utils \
    && rm -rf /var/lib/apt/lists/*
# CargoKit requests "stable" by name. Reuse the image's pinned toolchain.
RUN ln -s "$(rustc --print sysroot)" "$RUSTUP_HOME/toolchains/stable-x86_64-unknown-linux-gnu" \
    && rustup run stable cargo --version && rustup target list --installed --toolchain stable
RUN apt-get update && apt-get install -y --no-install-recommends libglew-dev at-spi2-core \
    && rm -rf /var/lib/apt/lists/*
USER builder
