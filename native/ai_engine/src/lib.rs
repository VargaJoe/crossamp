// CrossAmp - Copyright (c) 2026 VargaJoe
// SPDX-License-Identifier: LicenseRef-CrossAmp-1.0

// ai_engine/src/lib.rs
// Stub – will be filled in Story 09 (Offline Voice Commands).

/// Placeholder: returns the crate name to confirm it compiles.
pub fn name() -> &'static str {
    "ai_engine"
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn name_is_correct() {
        assert_eq!(name(), "ai_engine");
    }
}
