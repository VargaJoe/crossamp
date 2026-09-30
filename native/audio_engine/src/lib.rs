// audio_engine/src/lib.rs
pub mod api;
mod frb_generated;
mod gapless;
mod metadata;
mod media_source;
mod media_transport;
mod remote;
#[cfg(test)]
mod remote_tests;
mod player;
mod visualizer;

mod transition_dsp;
