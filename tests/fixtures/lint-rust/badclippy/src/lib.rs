//! lint-rust fixture with a clippy warning.

/// Returns the length of `items`.
pub fn count(items: &Vec<u8>) -> usize {
    items.len()
}
