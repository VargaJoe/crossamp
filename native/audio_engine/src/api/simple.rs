// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

/// Smoke-test: returns a greeting from Rust.
/// Verifies the Flutter↔Rust bridge is wired up correctly.
#[flutter_rust_bridge::frb(sync)]
pub fn ping(value: String) -> String {
    format!("pong: {value} (from Rust audio_engine)")
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ping_returns_pong() {
        let result = ping("hello".to_string());
        assert_eq!(result, "pong: hello (from Rust audio_engine)");
    }
}
