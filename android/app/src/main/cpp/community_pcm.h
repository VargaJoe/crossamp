// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

#pragma once
#include <algorithm>
#include <cstddef>
#include <cstdint>

namespace crossamp {
// Matches native/audio_engine/src/community_pcm.rs. Count is stereo frames.
struct CommunityPcm {
  uint32_t abi, count, rate, playing;
  uint64_t serial;
  float samples[2048];
};
static_assert(sizeof(CommunityPcm) == 8216, "Rust visualization ABI changed");
static_assert(offsetof(CommunityPcm, samples) == 24, "Rust PCM alignment changed");

struct PcmSlice {
  bool active;
  unsigned count;
  const float *samples;
};
inline PcmSlice LatestPcm(const CommunityPcm &pcm, uint64_t lastSerial) {
  // Rust expires its captured timestamp at 100 ms. Count=0 also represents
  // contention, stopped transport, and a new source with no decoded frame.
  const bool active = pcm.abi == 1 && pcm.playing != 0 && pcm.count > 0 &&
                      pcm.count <= 1024 && pcm.rate > 0 && pcm.serial != 0;
  const unsigned count = active && pcm.serial != lastSerial
                             ? std::min(pcm.count, 576U)
                             : 0;
  return {active, count, count ? pcm.samples + (pcm.count - count) * 2 : nullptr};
}
} // namespace crossamp
