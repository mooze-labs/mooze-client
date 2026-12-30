//! The SideShift id of a shift (`provider_id`), kept in the platform's
//! encrypted store.
//!
//! The live status is read with it ([`super::live`]). It also opens the
//! SideShift order page, so it is sensitive: it never goes to the plain
//! store, a log, an error or the hosts. [`OrderRef`] has no `Display`, and
//! its [`fmt::Debug`] hides it.
//!
//! One value per followed transfer, at `sideshift_order/<wallet_id>/<id>`,
//! deleted when the transfer needs no more polling. Losing one costs a
//! call: the backend returns it with the shift.

use std::fmt;

use super::entities::SideshiftShift;
use super::store::{segment, SideshiftStore};
use super::tracker::watch_ended;
use crate::ports::{KvStore, SecureStore};
use crate::store::json::{delete_prefix, get_string, put_string};
use crate::Result;

/// Key prefix of the order references in the secure store.
pub const ORDER_REF_PREFIX: &str = "sideshift_order/";

/// Longest SideShift id, as the backend accepts it.
const MAX_ORDER_REF_LEN: usize = 64;

/// The SideShift id of one shift.
#[derive(Clone, PartialEq, Eq)]
pub struct OrderRef(String);

impl fmt::Debug for OrderRef {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("OrderRef(hidden)")
    }
}

impl OrderRef {
    /// `None` for a text that is no SideShift id. The id becomes a segment
    /// of a URL: letters, digits, `-` and `_` only.
    pub fn new(text: &str) -> Option<Self> {
        let known = |b: u8| b.is_ascii_alphanumeric() || b == b'-' || b == b'_';
        let valid = !text.is_empty() && text.len() <= MAX_ORDER_REF_LEN && text.bytes().all(known);
        valid.then(|| Self(text.to_owned()))
    }

    /// The reference a backend reply carries.
    pub fn of(shift: &SideshiftShift) -> Option<Self> {
        shift.provider_id.as_deref().and_then(Self::new)
    }

    /// The id itself, for the URL of the live read and for the secure store.
    pub(super) fn expose(&self) -> &str {
        &self.0
    }
}

/// The order references of one wallet.
#[derive(Debug, Clone)]
pub struct OrderRefStore<S> {
    secure: S,
    wallet_id: String,
}

impl<S: SecureStore> OrderRefStore<S> {
    /// References of `wallet_id` over the encrypted store.
    pub fn new(secure: S, wallet_id: impl Into<String>) -> Self {
        Self { secure, wallet_id: wallet_id.into() }
    }

    fn prefix(&self) -> Result<String> {
        Ok(format!("{ORDER_REF_PREFIX}{}/", segment("wallet id", &self.wallet_id)?))
    }

    fn key(&self, id: &str) -> Result<String> {
        Ok(format!("{}{}", self.prefix()?, segment("transfer id", id)?))
    }

    /// The reference of the transfer `id`, if it is known.
    pub async fn get(&self, id: &str) -> Result<Option<OrderRef>> {
        Ok(get_string(&self.secure, &self.key(id)?).await?.as_deref().and_then(OrderRef::new))
    }

    /// Keeps the reference of the transfer `id`.
    pub async fn save(&self, id: &str, order: &OrderRef) -> Result<()> {
        put_string(&self.secure, &self.key(id)?, order.expose()).await
    }

    /// Forgets the reference of the transfer `id`.
    pub async fn delete(&self, id: &str) -> Result<()> {
        self.secure.delete(&self.key(id)?).await
    }

    /// Forgets the references of the transfers of `store` that need no more
    /// polling at `now_ms`, and of those it does not hold: a transfer can
    /// end its watch while the app is closed.
    pub async fn prune<K: KvStore>(&self, store: &SideshiftStore<K>, now_ms: u64) -> Result<()> {
        let prefix = self.prefix()?;
        for key in self.secure.list_keys(&prefix).await? {
            let Some(id) = key.strip_prefix(&prefix) else { continue };
            // The record is written before its reference, so a reference
            // without one belongs to no transfer in progress.
            let record = store.get(id).await?;
            if record.is_none_or(|r| watch_ended(&r.shift, now_ms)) {
                self.secure.delete(&key).await?;
            }
        }
        Ok(())
    }
}

/// Forgets every reference, of every wallet.
pub async fn clear_order_refs<S: SecureStore>(secure: &S) -> Result<()> {
    delete_prefix(secure, ORDER_REF_PREFIX).await.map(|_| ())
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use serde_json::json;

    use super::*;
    use crate::sideshift::store::tests::{send_record, shift_with, ID};
    use crate::testing::{block_on, MemoryKv};

    #[test]
    fn only_a_plain_id_is_a_reference_and_debug_hides_it() {
        let order = OrderRef::new("c3a4e1b2c4d5").unwrap();
        assert_eq!(order.expose(), "c3a4e1b2c4d5");
        assert_eq!(format!("{order:?}"), "OrderRef(hidden)");
        let long = "a".repeat(MAX_ORDER_REF_LEN + 1);
        for text in ["", "a/b", "a?b", "a#b", "..", "a b", "a%2f", "é", long.as_str()] {
            assert!(OrderRef::new(text).is_none(), "{text}");
        }
        assert_eq!(OrderRef::of(&shift_with(json!({}))), Some(order));
        assert_eq!(OrderRef::of(&shift_with(json!({"provider_id": null}))), None);
    }

    #[test]
    fn the_references_of_a_wallet_are_its_own() {
        let secure = MemoryKv::new();
        let order = OrderRef::new("c3a4e1b2c4d5").unwrap();
        block_on(async {
            let mine = OrderRefStore::new(secure.clone(), "w1");
            let other = OrderRefStore::new(secure.clone(), "w2");
            mine.save(ID, &order).await.unwrap();
            assert_eq!(mine.get(ID).await.unwrap(), Some(order.clone()));
            assert_eq!(other.get(ID).await.unwrap(), None);
            // A slash would reach the references of another wallet.
            assert!(mine.get("w2/a").await.is_err());
            assert!(OrderRefStore::new(secure.clone(), "w1/a").save("b", &order).await.is_err());

            mine.delete(ID).await.unwrap();
            assert_eq!(mine.get(ID).await.unwrap(), None);
            mine.save(ID, &order).await.unwrap();
            other.save("x", &order).await.unwrap();
            secure.put("jwt", b"token".to_vec()).await.unwrap();
            clear_order_refs(&secure).await.unwrap();
            assert_eq!(secure.list_keys("").await.unwrap(), ["jwt"]);
        });
    }

    #[test]
    fn prune_keeps_only_the_references_still_polled() {
        let (kv, secure) = (MemoryKv::new(), MemoryKv::new());
        let order = OrderRef::new("c3a4e1b2c4d5").unwrap();
        block_on(async {
            let store = SideshiftStore::new(kv, "w1");
            let orders = OrderRefStore::new(secure.clone(), "w1");
            let other = OrderRefStore::new(secure, "w2");
            store.create(send_record("open", 1)).await.unwrap();
            store.create(send_record("done", 1)).await.unwrap();
            store.apply(shift_with(json!({"id": "done", "status": "settled"})), 2).await.unwrap();
            for id in ["open", "done", "gone"] {
                orders.save(id, &order).await.unwrap();
            }
            other.save("open", &order).await.unwrap();

            orders.prune(&store, 3).await.unwrap();

            assert!(orders.get("open").await.unwrap().is_some());
            assert!(orders.get("done").await.unwrap().is_none());
            assert!(orders.get("gone").await.unwrap().is_none());
            assert!(other.get("open").await.unwrap().is_some());
        });
    }
}
