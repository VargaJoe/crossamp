// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-2.0

// audio_engine/src/lib.rs
pub mod api;
mod collection_edit;
mod community_pcm;
mod frb_generated;
mod gapless;
mod karaoke;
mod media_source;
#[cfg(not(target_os = "android"))]
mod media_transport;
mod metadata;
mod player;
mod practice_dsp;
mod remote;
mod takes;
mod vocal;
#[cfg(test)]
mod remote_tests;
mod visualizer;

mod transition_dsp;

#[cfg(target_os = "android")]
mod android;

#[cfg(all(target_os = "android", feature = "android-decoder-proof"))]
mod android_decoder_proof;
