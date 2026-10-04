// audio_engine/src/lib.rs
pub mod api;
mod frb_generated;
mod gapless;
mod media_source;
mod media_transport;
mod metadata;
mod player;
mod remote;
#[cfg(test)]
mod remote_tests;
mod visualizer;

mod transition_dsp;
