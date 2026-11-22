//! PIN hashing for the app's PIN service.
//!
//! The hash is slow and memory-hard on purpose (about 16 MiB, a few hundred
//! milliseconds on a phone). `pin_hash` and `pin_verify` are not `sync`, so
//! they run on the bridge's worker pool, never on the UI thread. The app
//! keeps the hash and the lockout in its secure storage; the core keeps
//! nothing.

use flutter_rust_bridge::frb;

pub use super::types::*;

/// Hashes `pin` with a fresh random salt: `v2$scrypt$ln=..,r=..,p=..$<salt>$<hash>`.
/// A PIN shorter than six characters is `invalidInput`.
pub fn pin_hash(pin: String) -> Result<String, CoreError> {
    mooze_core::auth::hash_pin(&pin).map_err(CoreError::from)
}

/// Whether `pin` matches the v2 hash `stored`, compared in constant time.
/// A malformed `stored` is `invalidInput`, never a match.
pub fn pin_verify(pin: String, stored: String) -> Result<bool, CoreError> {
    mooze_core::auth::verify_pin(&pin, &stored).map_err(CoreError::from)
}

/// Whether `stored` is not a v2 hash with the current parameters, so the
/// app rehashes the PIN after the next successful check.
#[frb(sync)]
pub fn pin_hash_needs_upgrade(stored: String) -> bool {
    mooze_core::auth::pin_hash_needs_upgrade(&stored)
}
