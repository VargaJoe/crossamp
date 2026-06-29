// skin_engine/src/lib.rs
// Stub – will be filled in Story 02 (WSZ Skin Parser).

/// Placeholder: returns the crate name to confirm it compiles.
pub fn name() -> &'static str {
    "skin_engine"
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn name_is_correct() {
        assert_eq!(name(), "skin_engine");
    }
}
