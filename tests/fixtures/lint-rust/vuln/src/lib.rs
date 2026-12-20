//! lint-rust fixture whose lockfile holds a dependency under a RustSec advisory.

use smallvec::SmallVec;

/// Collects `items` inline.
pub fn collect(items: &[u8]) -> SmallVec<[u8; 4]> {
    items.iter().copied().collect()
}
