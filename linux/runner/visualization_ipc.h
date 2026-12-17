// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#pragma once

#include <cstdint>

namespace visualization {

// Matches CommunityPcm in native/audio_engine/src/community_pcm.rs.
struct Pcm {
  uint32_t abi, count, rate, playing;
  uint64_t serial;
  float samples[2048];
};
static_assert(sizeof(Pcm) == 8216, "Unexpected Rust PCM layout");

// One private SOCK_SEQPACKET pair per renderer. The owner sends a complete
// snapshot only after the previous frame has been acknowledged.
constexpr int kRendererFd = 3;
struct Frame {
  uint64_t parent;
  int32_t x, y, width, height;
  uint32_t sequence, preset_id, fps;
  bool visible;
  char path[4096];
  Pcm pcm;
};

struct RendererStatus {
  uint64_t frames, pcm_frames;
  uint32_t sequence, preset_id;
  bool visible, audio_active;
  char error[512];
};

}  // namespace visualization
