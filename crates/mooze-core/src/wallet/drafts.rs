//! Sends built for review, kept unsigned until the user confirms them.
//!
//! The review shows one built transaction, and confirming it signs that
//! same transaction. Building again at confirm time could pick other coins
//! or a higher fee, and a drain would sweep a deposit that arrived after
//! the review.
//!
//! Drafts live in the wallet's memory only: a wallet that is replaced
//! (deleted, imported, reconnected) or an app restart drops them, and the
//! user reviews again.

use crate::{Error, Result};

/// How long a draft can be confirmed after it was built.
pub const DRAFT_TTL_MS: u64 = 10 * 60 * 1000;

/// Drafts kept per wallet. A review may be built a few times while it is
/// open; past this, the oldest goes first.
const MAX_DRAFTS: usize = 8;

struct Kept<T> {
    id: String,
    expires_at_ms: u64,
    value: T,
}

/// The drafts of one wallet.
pub(crate) struct DraftBook<T> {
    kept: Vec<Kept<T>>,
}

impl<T> Default for DraftBook<T> {
    fn default() -> Self {
        Self { kept: Vec::new() }
    }
}

impl<T> DraftBook<T> {
    /// Keeps `value` and returns its id and the time it expires.
    ///
    /// The id is random, so the id of a draft of another wallet, or of an
    /// earlier run, never names a draft here.
    pub fn insert(&mut self, now_ms: u64, value: T) -> (String, u64) {
        self.kept.retain(|d| d.expires_at_ms > now_ms);
        if self.kept.len() >= MAX_DRAFTS {
            self.kept.remove(0);
        }
        let salt: u128 = bdk_wallet::bitcoin::secp256k1::rand::random();
        let id = format!("{salt:032x}");
        let expires_at_ms = now_ms.saturating_add(DRAFT_TTL_MS);
        self.kept.push(Kept { id: id.clone(), expires_at_ms, value });
        (id, expires_at_ms)
    }

    /// [`Self::insert`] for a draft that cannot outlive `until_ms`, for
    /// example a PayJoin order that expires before [`DRAFT_TTL_MS`].
    pub fn insert_until(&mut self, now_ms: u64, value: T, until_ms: u64) -> (String, u64) {
        let (id, expires_at_ms) = self.insert(now_ms, value);
        let expires_at_ms = expires_at_ms.min(until_ms);
        if let Some(kept) = self.kept.iter_mut().find(|d| d.id == id) {
            kept.expires_at_ms = expires_at_ms;
        }
        (id, expires_at_ms)
    }

    /// The draft `id`, left in place. `None` when it is unknown or expired.
    pub fn peek(&self, id: &str, now_ms: u64) -> Option<&T> {
        self.kept.iter().find(|d| d.id == id && now_ms < d.expires_at_ms).map(|d| &d.value)
    }

    /// Takes the draft `id` out: a draft is confirmed at most once.
    pub fn take(&mut self, id: &str, now_ms: u64) -> Result<T> {
        let Some(i) = self.kept.iter().position(|d| d.id == id) else {
            return Err(stale("unknown draft"));
        };
        let kept = self.kept.remove(i);
        if now_ms >= kept.expires_at_ms {
            return Err(stale("expired"));
        }
        Ok(kept.value)
    }
}

/// [`Error::DraftStale`] with `reason`.
pub(crate) fn stale(reason: impl Into<String>) -> Error {
    Error::DraftStale { reason: reason.into() }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_draft_is_taken_once_and_only_before_it_expires() {
        let mut book = DraftBook::default();
        let (a, expires) = book.insert(1_000, "a");
        assert_eq!(expires, 1_000 + DRAFT_TTL_MS);
        assert_eq!(book.take(&a, 2_000), Ok("a"));
        assert!(matches!(book.take(&a, 2_000), Err(Error::DraftStale { .. })), "used once");

        let (b, expires) = book.insert(1_000, "b");
        assert!(matches!(book.take(&b, expires), Err(Error::DraftStale { .. })), "expired");
        let (c, expires) = book.insert(1_000, "c");
        assert_eq!(book.take(&c, expires - 1), Ok("c"));
    }

    #[test]
    fn a_draft_can_expire_before_its_ttl_and_be_read_without_being_taken() {
        let mut book = DraftBook::default();
        let (a, expires) = book.insert_until(1_000, "a", 5_000);
        assert_eq!(expires, 5_000);
        assert_eq!(book.peek(&a, 4_999), Some(&"a"));
        assert_eq!(book.peek(&a, 5_000), None, "expired");
        assert!(matches!(book.take(&a, 5_000), Err(Error::DraftStale { .. })));
        let (b, expires) = book.insert_until(1_000, "b", u64::MAX);
        assert_eq!(expires, 1_000 + DRAFT_TTL_MS, "never beyond the TTL");
        assert_eq!(book.peek(&b, 2_000), Some(&"b"));
        assert_eq!(book.take(&b, 2_000), Ok("b"), "peeking leaves it in place");
    }

    #[test]
    fn ids_are_unrelated_and_the_oldest_draft_goes_first() {
        let mut book = DraftBook::default();
        let ids: Vec<String> = (0..=MAX_DRAFTS).map(|i| book.insert(0, i).0).collect();
        let mut unique = ids.clone();
        unique.sort();
        unique.dedup();
        assert_eq!(unique.len(), ids.len());
        assert!(book.take(&ids[0], 1).is_err(), "dropped for the newest");
        assert_eq!(book.take(&ids[MAX_DRAFTS], 1), Ok(MAX_DRAFTS));
        assert!(matches!(book.take("not-a-draft", 1), Err(Error::DraftStale { .. })));
    }
}
