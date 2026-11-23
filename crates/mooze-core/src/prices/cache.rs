//! Persistent last-known prices.

use std::future::Future;

use serde::{Deserialize, Serialize};

use super::{is_stale_price, is_valid_price, Currency, PriceOrigin, PriceService, TimedPrice};
use crate::domain::Asset;
use crate::ports::{Clock, KvStore, MaybeSend};
use crate::{Error, Result};

/// Key prefix of cached prices. Full key: `cached_price_<assetId>_<currency>`.
pub const CACHE_KEY_PREFIX: &str = "cached_price_";

/// One cached price. The JSON shape is part of the stored format.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CachedPriceData {
    pub price: f64,
    /// Milliseconds since the Unix epoch.
    pub timestamp: i64,
    pub currency: String,
    #[serde(rename = "assetId")]
    pub asset_id: String,
}

impl CachedPriceData {
    /// Age at `now_ms`. Negative when the timestamp is in the future.
    pub fn age_ms(&self, now_ms: u64) -> i64 {
        now_ms as i64 - self.timestamp
    }

    /// True if the price may no longer convert money at `now_ms` (see [`is_stale_price`]).
    /// The UI may still show it, with its age.
    pub fn is_stale(&self, now_ms: u64) -> bool {
        is_stale_price(self.timestamp, now_ms)
    }

    /// The price with the time it was fetched.
    pub fn to_timed(&self) -> TimedPrice {
        let fetched_at_ms = u64::try_from(self.timestamp).unwrap_or(0);
        TimedPrice { price: self.price, fetched_at_ms, origin: PriceOrigin::Cache }
    }

    /// Parses a stored entry. An entry without a usable price is corrupt.
    fn decode(bytes: &[u8]) -> Option<Self> {
        serde_json::from_slice::<Self>(bytes).ok().filter(|d| is_valid_price(d.price))
    }

    /// True if the age in whole minutes is at most 5.
    /// NOTE: this is the cache's "valid" tier, as in the app's cache. Whether a price may convert
    /// money is [`Self::is_stale`].
    pub fn is_valid(&self, now_ms: u64) -> bool {
        self.age_ms(now_ms) / 60_000 <= 5
    }

    /// True if the age in whole hours is at most 1.
    pub fn is_recent_enough(&self, now_ms: u64) -> bool {
        self.age_ms(now_ms) / 3_600_000 <= 1
    }

    /// Age in whole minutes, truncated toward zero.
    pub fn age_minutes(&self, now_ms: u64) -> i64 {
        self.age_ms(now_ms) / 60_000
    }
}

/// Reads and writes [`CachedPriceData`] in a [`KvStore`].
#[derive(Debug, Clone)]
pub struct PriceCacheService<K, C> {
    kv: K,
    clock: C,
}

impl<K: KvStore, C: Clock> PriceCacheService<K, C> {
    /// Cache over a store and a clock.
    pub fn new(kv: K, clock: C) -> Self {
        Self { kv, clock }
    }

    /// Storage key for one asset and currency.
    pub fn cache_key(asset: Asset, currency: Currency) -> String {
        format!("{CACHE_KEY_PREFIX}{}_{}", asset.id(), currency.name())
    }

    /// Current time from the clock.
    pub fn now_ms(&self) -> u64 {
        self.clock.now_ms()
    }

    /// Stores `price` with the current time. A price that is not usable is refused, and the
    /// last good entry stays.
    pub async fn cache_price(&self, asset: Asset, price: f64, currency: Currency) -> Result<()> {
        if !is_valid_price(price) {
            return Err(Error::invalid(format!("price must be finite and above zero, got {price}")));
        }
        let data = CachedPriceData {
            price,
            timestamp: self.clock.now_ms() as i64,
            currency: currency.name().to_owned(),
            asset_id: asset.id().to_owned(),
        };
        self.kv.put(&Self::cache_key(asset, currency), serde_json::to_vec(&data)?).await
    }

    /// Reads the entry. A corrupt entry, or one without a usable price, is deleted and gives `None`.
    pub async fn get_cached_price(&self, asset: Asset, currency: Currency) -> Result<Option<CachedPriceData>> {
        let key = Self::cache_key(asset, currency);
        let Some(bytes) = self.kv.get(&key).await? else { return Ok(None) };
        match CachedPriceData::decode(&bytes) {
            Some(data) => Ok(Some(data)),
            None => {
                self.kv.delete(&key).await?;
                Ok(None)
            }
        }
    }

    async fn price_if(
        &self,
        asset: Asset,
        currency: Currency,
        ok: impl Fn(&CachedPriceData, u64) -> bool,
    ) -> Result<Option<f64>> {
        let now = self.clock.now_ms();
        Ok(self.get_cached_price(asset, currency).await?.filter(|d| ok(d, now)).map(|d| d.price))
    }

    /// Price younger than 6 minutes.
    pub async fn get_valid_cached_price(&self, asset: Asset, currency: Currency) -> Result<Option<f64>> {
        self.price_if(asset, currency, CachedPriceData::is_valid).await
    }

    /// Price younger than 2 hours.
    pub async fn get_emergency_cached_price(&self, asset: Asset, currency: Currency) -> Result<Option<f64>> {
        self.price_if(asset, currency, CachedPriceData::is_recent_enough).await
    }

    /// Any cached price.
    pub async fn get_any_cached_price(&self, asset: Asset, currency: Currency) -> Result<Option<f64>> {
        self.price_if(asset, currency, |_, _| true).await
    }

    /// Deletes corrupt entries and entries without a usable price. Expired entries stay.
    pub async fn clean_expired_cache(&self) -> Result<()> {
        for key in self.kv.list_keys(CACHE_KEY_PREFIX).await? {
            if let Some(bytes) = self.kv.get(&key).await? {
                if CachedPriceData::decode(&bytes).is_none() {
                    self.kv.delete(&key).await?;
                }
            }
        }
        Ok(())
    }
}

/// Wraps a [`PriceService`] and falls back to the cache.
///
/// A fresh price is saved. Without a fresh price it answers with the cached price of any age;
/// [`PriceService::get_coin_quote`] tells its age. Errors and unusable prices from the wrapped
/// service count as "no price".
#[derive(Debug, Clone)]
pub struct CachedPriceService<S, K, C> {
    inner: S,
    cache: PriceCacheService<K, C>,
    currency: Currency,
}

impl<S: PriceService, K: KvStore, C: Clock> CachedPriceService<S, K, C> {
    /// Wraps `inner`.
    pub fn new(inner: S, cache: PriceCacheService<K, C>, currency: Currency) -> Self {
        Self { inner, cache, currency }
    }

    /// The cache this service writes to.
    pub fn cache(&self) -> &PriceCacheService<K, C> {
        &self.cache
    }

    /// Deletes corrupt cache entries.
    pub async fn clean_expired_cache(&self) -> Result<()> {
        self.cache.clean_expired_cache().await
    }

    /// True if any entry exists for the asset.
    pub async fn has_cached_price(&self, asset: Asset, currency: Option<Currency>) -> Result<bool> {
        Ok(self.cache.get_cached_price(asset, currency.unwrap_or(self.currency)).await?.is_some())
    }

    /// Age of the cached entry in whole minutes.
    pub async fn get_cache_age_in_minutes(&self, asset: Asset, currency: Option<Currency>) -> Result<Option<i64>> {
        let now = self.cache.now_ms();
        let data = self.cache.get_cached_price(asset, currency.unwrap_or(self.currency)).await?;
        Ok(data.map(|d| d.age_minutes(now)))
    }
}

impl<S: PriceService, K: KvStore, C: Clock> PriceService for CachedPriceService<S, K, C> {
    fn currency(&self) -> Currency {
        self.currency
    }

    fn get_coin_price(
        &self,
        asset: Asset,
        currency: Option<Currency>,
    ) -> impl Future<Output = Result<Option<f64>>> + MaybeSend {
        let quote = self.get_coin_quote(asset, currency, self.cache.now_ms());
        async move { Ok(quote.await?.map(|q| q.price)) }
    }

    fn get_coin_quote(
        &self,
        asset: Asset,
        currency: Option<Currency>,
        now_ms: u64,
    ) -> impl Future<Output = Result<Option<TimedPrice>>> + MaybeSend {
        let target = currency.unwrap_or(self.currency);
        async move {
            if let Ok(Some(fresh)) = self.inner.get_coin_quote(asset, Some(target), now_ms).await {
                if is_valid_price(fresh.price) {
                    // Only a live price is stored: storing a cached one would stamp it as new.
                    if fresh.origin == PriceOrigin::Live {
                        let _ = self.cache.cache_price(asset, fresh.price, target).await;
                    }
                    return Ok(Some(fresh));
                }
            }
            Ok(self.cache.get_cached_price(asset, target).await?.map(|d| d.to_timed()))
        }
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
pub(crate) mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex};

    use super::*;
    use crate::prices::{MAX_PRICE_AGE_MS, MAX_PRICE_CLOCK_SKEW_MS};
    use crate::testing::{block_on, FixedClock, MemoryKv};

    /// Price service that answers from a script and counts calls.
    /// Its quotes keep unusable prices, so callers must check them themselves.
    #[derive(Debug, Default)]
    pub(crate) struct ScriptedPrices {
        pub answer: Mutex<Option<Result<Option<f64>>>>,
        /// When set, quotes come from a cache with this time instead of live.
        pub cached_at: Mutex<Option<u64>>,
        pub calls: AtomicUsize,
    }

    impl ScriptedPrices {
        pub(crate) fn new(answer: Result<Option<f64>>) -> Arc<Self> {
            Arc::new(Self { answer: Mutex::new(Some(answer)), ..Default::default() })
        }
        pub(crate) fn set(&self, answer: Result<Option<f64>>) {
            *self.answer.lock().unwrap() = Some(answer);
        }
        pub(crate) fn set_cached_at(&self, at: Option<u64>) {
            *self.cached_at.lock().unwrap() = at;
        }
    }

    impl PriceService for ScriptedPrices {
        fn currency(&self) -> Currency {
            Currency::Brl
        }
        fn get_coin_price(
            &self,
            _: Asset,
            _: Option<Currency>,
        ) -> impl Future<Output = Result<Option<f64>>> + MaybeSend {
            self.calls.fetch_add(1, Ordering::SeqCst);
            std::future::ready(self.answer.lock().unwrap().clone().unwrap_or(Ok(None)))
        }
        fn get_coin_quote(
            &self,
            asset: Asset,
            currency: Option<Currency>,
            now_ms: u64,
        ) -> impl Future<Output = Result<Option<TimedPrice>>> + MaybeSend {
            let cached_at = *self.cached_at.lock().unwrap();
            let price = self.get_coin_price(asset, currency);
            async move {
                Ok(price.await?.map(|price| match cached_at {
                    Some(at) => TimedPrice { price, fetched_at_ms: at, origin: PriceOrigin::Cache },
                    None => TimedPrice { price, fetched_at_ms: now_ms, origin: PriceOrigin::Live },
                }))
            }
        }
    }

    /// Zero, negative, NaN and infinite prices.
    pub(crate) const UNUSABLE: [f64; 6] = [0.0, -0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY];

    const T0: u64 = 1_759_686_400_000;

    #[test]
    fn key_and_json_shape() {
        let key = PriceCacheService::<MemoryKv, FixedClock>::cache_key(Asset::Usdt, Currency::Brl);
        assert_eq!(key, format!("cached_price_{}_brl", crate::domain::USDT_ASSET_ID));
        let kv = MemoryKv::new();
        let cache = PriceCacheService::new(kv.clone(), FixedClock::new(T0));
        block_on(async {
            cache.cache_price(Asset::Btc, 600_000.5, Currency::Brl).await.unwrap();
            let raw = kv.get("cached_price_btc-native-blockchain_brl").await.unwrap().unwrap();
            let v: serde_json::Value = serde_json::from_slice(&raw).unwrap();
            assert_eq!(
                v,
                serde_json::json!({"price": 600000.5, "timestamp": T0, "currency": "brl", "assetId": "btc-native-blockchain"})
            );
        });
    }

    #[test]
    fn ttl_windows() {
        let d = CachedPriceData { price: 1.0, timestamp: T0 as i64, currency: "brl".into(), asset_id: "x".into() };
        assert!(d.is_valid(T0 + 6 * 60_000 - 1));
        assert!(!d.is_valid(T0 + 6 * 60_000));
        assert!(d.is_recent_enough(T0 + 2 * 3_600_000 - 1));
        assert!(!d.is_recent_enough(T0 + 2 * 3_600_000));
        assert!(d.is_valid(T0 - 10 * 60_000)); // future timestamps count as valid, by design
        assert_eq!(d.age_minutes(T0 + 125_000), 2);
    }

    #[test]
    fn corrupt_entries_are_removed() {
        let kv = MemoryKv::new();
        let cache = PriceCacheService::new(kv.clone(), FixedClock::new(T0));
        block_on(async {
            let key = PriceCacheService::<MemoryKv, FixedClock>::cache_key(Asset::Btc, Currency::Usd);
            kv.put(&key, b"{oops".to_vec()).await.unwrap();
            kv.put("cached_price_bad", b"[]".to_vec()).await.unwrap();
            kv.put("other", b"x".to_vec()).await.unwrap();
            assert_eq!(cache.get_cached_price(Asset::Btc, Currency::Usd).await.unwrap(), None);
            assert_eq!(kv.get(&key).await.unwrap(), None);
            cache.clean_expired_cache().await.unwrap();
            assert_eq!(kv.list_keys("").await.unwrap(), vec!["other"]);
        });
    }

    #[test]
    fn fresh_then_cache_fallback() {
        let clock = Arc::new(FixedClock::new(T0));
        let inner = ScriptedPrices::new(Ok(Some(100.0)));
        let svc = CachedPriceService::new(
            inner.clone(),
            PriceCacheService::new(MemoryKv::new(), clock.clone()),
            Currency::Brl,
        );
        block_on(async {
            assert_eq!(svc.get_coin_price(Asset::Btc, None).await.unwrap(), Some(100.0));
            inner.set(Err(Error::Network("down".into())));
            clock.advance(3 * 3_600_000);
            assert_eq!(svc.get_coin_price(Asset::Btc, None).await.unwrap(), Some(100.0)); // any-age fallback
            assert_eq!(svc.get_cache_age_in_minutes(Asset::Btc, None).await.unwrap(), Some(180));
            assert!(svc.has_cached_price(Asset::Btc, None).await.unwrap());
            assert!(!svc.has_cached_price(Asset::Btc, Some(Currency::Usd)).await.unwrap());
            inner.set(Ok(None));
            assert_eq!(svc.get_coin_price(Asset::Usdt, None).await.unwrap(), None);
        });
    }

    #[test]
    fn cache_refuses_unusable_prices_and_keeps_the_last_good_one() {
        let kv = MemoryKv::new();
        let cache = PriceCacheService::new(kv.clone(), FixedClock::new(T0));
        block_on(async {
            for bad in UNUSABLE {
                let err = cache.cache_price(Asset::Usdt, bad, Currency::Brl).await.unwrap_err();
                assert!(matches!(err, Error::InvalidInput(_)), "{bad}: {err:?}");
            }
            assert!(kv.list_keys("").await.unwrap().is_empty());
            cache.cache_price(Asset::Btc, 100.0, Currency::Brl).await.unwrap();
            for bad in UNUSABLE {
                assert!(cache.cache_price(Asset::Btc, bad, Currency::Brl).await.is_err());
            }
            assert_eq!(cache.get_any_cached_price(Asset::Btc, Currency::Brl).await.unwrap(), Some(100.0));
        });
    }

    #[test]
    fn stored_unusable_prices_count_as_corrupt() {
        let kv = MemoryKv::new();
        let cache = PriceCacheService::new(kv.clone(), FixedClock::new(T0));
        let entry = |price: serde_json::Value| {
            serde_json::to_vec(&serde_json::json!({"price": price, "timestamp": T0, "currency": "brl", "assetId": "x"}))
                .unwrap()
        };
        block_on(async {
            let key = PriceCacheService::<MemoryKv, FixedClock>::cache_key(Asset::Btc, Currency::Brl);
            for bad in [serde_json::json!(0.0), serde_json::json!(-2.5), serde_json::Value::Null] {
                kv.put(&key, entry(bad.clone())).await.unwrap();
                assert_eq!(cache.get_cached_price(Asset::Btc, Currency::Brl).await.unwrap(), None, "{bad}");
                assert_eq!(kv.get(&key).await.unwrap(), None);
            }
            kv.put("cached_price_zero", entry(serde_json::json!(0))).await.unwrap();
            kv.put("cached_price_good", entry(serde_json::json!(5.4))).await.unwrap();
            cache.clean_expired_cache().await.unwrap();
            assert_eq!(kv.list_keys("").await.unwrap(), vec!["cached_price_good"]);
        });
    }

    #[test]
    fn stale_flag_at_the_five_minute_boundary() {
        let d = CachedPriceData { price: 1.0, timestamp: T0 as i64, currency: "brl".into(), asset_id: "x".into() };
        assert!(!d.is_stale(T0));
        assert!(!d.is_stale(T0 + MAX_PRICE_AGE_MS));
        assert!(d.is_stale(T0 + MAX_PRICE_AGE_MS + 1));
        assert!(!d.is_stale(T0 - MAX_PRICE_CLOCK_SKEW_MS));
        assert!(d.is_stale(T0 - MAX_PRICE_CLOCK_SKEW_MS - 1));
        assert_eq!((d.age_ms(T0 + 125_000), d.age_ms(T0 - 1)), (125_000, -1));
        let timed = d.to_timed();
        assert_eq!(timed, TimedPrice { price: 1.0, fetched_at_ms: T0, origin: PriceOrigin::Cache });
        assert!(!timed.is_stale(T0 + MAX_PRICE_AGE_MS));
        assert!(timed.is_stale(T0 + MAX_PRICE_AGE_MS + 1));
        let negative = CachedPriceData { timestamp: -1, ..d };
        assert_eq!(negative.to_timed().fetched_at_ms, 0);
        assert!(negative.is_stale(T0));
    }

    #[test]
    fn cached_quote_carries_its_age_and_stale_flag() {
        let clock = Arc::new(FixedClock::new(T0));
        let inner = ScriptedPrices::new(Ok(Some(100.0)));
        let svc = CachedPriceService::new(
            inner.clone(),
            PriceCacheService::new(MemoryKv::new(), clock.clone()),
            Currency::Brl,
        );
        block_on(async {
            let live = svc.get_coin_quote(Asset::Btc, None, T0).await.unwrap().unwrap();
            assert_eq!(live, TimedPrice { price: 100.0, fetched_at_ms: T0, origin: PriceOrigin::Live });
            inner.set(Err(Error::Network("down".into())));
            clock.advance(MAX_PRICE_AGE_MS);
            let cached = svc.get_coin_quote(Asset::Btc, None, clock.now_ms()).await.unwrap().unwrap();
            assert_eq!(cached, TimedPrice { price: 100.0, fetched_at_ms: T0, origin: PriceOrigin::Cache });
            assert_eq!(cached.age_ms(clock.now_ms()), MAX_PRICE_AGE_MS);
            assert!(!cached.is_stale(clock.now_ms()));
            clock.advance(1);
            assert!(cached.is_stale(clock.now_ms()));
            // Display may still show the stale price.
            assert_eq!(svc.get_coin_price(Asset::Btc, None).await.unwrap(), Some(100.0));
        });
    }

    #[test]
    fn unusable_live_price_falls_back_to_the_cache() {
        let clock = Arc::new(FixedClock::new(T0));
        let inner = ScriptedPrices::new(Ok(Some(100.0)));
        let svc = CachedPriceService::new(
            inner.clone(),
            PriceCacheService::new(MemoryKv::new(), clock.clone()),
            Currency::Brl,
        );
        block_on(async {
            for bad in UNUSABLE {
                inner.set(Ok(Some(bad)));
                assert_eq!(svc.get_coin_price(Asset::Btc, None).await.unwrap(), None, "{bad}");
            }
            inner.set(Ok(Some(100.0)));
            svc.get_coin_price(Asset::Btc, None).await.unwrap();
            clock.advance(60_000);
            for bad in UNUSABLE {
                inner.set(Ok(Some(bad)));
                let quote = svc.get_coin_quote(Asset::Btc, None, clock.now_ms()).await.unwrap();
                assert_eq!(quote, Some(TimedPrice { price: 100.0, fetched_at_ms: T0, origin: PriceOrigin::Cache }));
            }
        });
    }

    #[test]
    fn a_cached_answer_from_the_inner_service_is_not_stored_again() {
        let kv = MemoryKv::new();
        let inner = ScriptedPrices::new(Ok(Some(50.0)));
        inner.set_cached_at(Some(T0 - 3_600_000));
        let svc =
            CachedPriceService::new(inner, PriceCacheService::new(kv.clone(), FixedClock::new(T0)), Currency::Brl);
        block_on(async {
            let quote = svc.get_coin_quote(Asset::Btc, None, T0).await.unwrap().unwrap();
            assert_eq!((quote.fetched_at_ms, quote.origin), (T0 - 3_600_000, PriceOrigin::Cache));
            assert!(kv.list_keys("").await.unwrap().is_empty());
        });
    }
}
