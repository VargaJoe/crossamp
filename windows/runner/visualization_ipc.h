// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#pragma once
#include <cstdint>
#include <windows.h>
namespace crossamp::visualization {
constexpr uint32_t kAbi = 1;
struct Pcm {
  uint32_t abi, count, rate, playing;
  uint64_t serial;
  float samples[2048];
};
enum class Op : uint32_t {
  none,
  preset,
  fullscreen,
  resize,
  visible,
  fps,
  capture,
  close,
  key
};
struct Command {
  Op op;
  int a, b;
  wchar_t path[32768];
};
struct Status {
  uint64_t frames, pcmFrames, hash;
  double rms, fps;
  uint32_t width, height, rate, alive, visible, fullscreen, event;
  uint32_t commands, outerWidth, outerHeight, audioActive;
  wchar_t preset[256];
  wchar_t error[1024], gpu[256];
  uint32_t renderWidth, renderHeight, keyboardFocused, threadFocused,
      foreground;
};
struct Shared {
  uint32_t abi;
  Pcm pcm;
  uint64_t updated;
  uint32_t read, write;
  Command commands[4];
  Status status;
  uint64_t surface;
  int surfaceX, surfaceY, surfaceWidth, surfaceHeight;
  uint32_t surfaceRevision;
};
} // namespace crossamp::visualization
