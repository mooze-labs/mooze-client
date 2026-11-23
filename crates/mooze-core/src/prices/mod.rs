//! Fiat prices for the wallet assets.
//!
//! Sources: Binance (`data-api.binance.vision`) and CoinGecko. [`CachedPriceService`] keeps the
//! last price in a [`KvStore`](crate::ports::KvStore). [`HybridPriceService`] falls back from the
//! primary source to the other one. [`PriceQuotesStore`] holds the quotes the UI shows.
//!
//! Every price the module accepts, caches or combines is finite and above zero (see
//! [`is_valid_price`]); anything else counts as no price. A cached price keeps the time it was
//! fetched, and [`is_stale_price`] tells whether it may still convert money.

mod binance;
mod cache;
mod coingecko;
mod history;
mod hybrid;
pub use history::coingecko_history;
mod quotes;
mod settings;

use std::future::Future;

use serde::{Deserialize, Serialize};

pub use binance::{
    BinanceClient, BinanceDailyPriceVariationService, BinancePriceService, BINANCE_API_URL, BINANCE_CACHE_TTL_MS,
    BINANCE_SYMBOLS,
};
pub use cache::{CachedPriceData, CachedPriceService, PriceCacheService, CACHE_KEY_PREFIX};
pub use coingecko::{CoingeckoPriceService, COINGECKO_BASE_URL};
pub use hybrid::{Connectivity, HybridPriceService, StandardHybridPriceService};
pub use quotes::{PriceQuote, PriceQuotes, PriceQuotesStore, PRICE_REFRESH_INTERVAL_MS, QUOTE_ASSETS};
pub use settings::{CurrencyController, CurrencyItem, PriceSettingsRepository};

use crate::domain::Asset;
use crate::ports::{MaybeSend, MaybeSync};
use crate::Result;

/// Fiat currency for prices.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Currency {
    #[default]
    Brl,
    Usd,
}

impl Currency {
    /// Lower-case name. Used in URLs and storage keys.
    pub fn name(self) -> &'static str {
        match self {
            Currency::Brl => "brl",
            Currency::Usd => "usd",
        }
    }

    /// Upper-case code: `BRL`, `USD`.
    pub fn code(self) -> &'static str {
        match self {
            Currency::Brl => "BRL",
            Currency::Usd => "USD",
        }
    }

    /// Symbol: `R$` or `$`.
    pub fn symbol(self) -> &'static str {
        match self {
            Currency::Brl => "R$",
            Currency::Usd => "$",
        }
    }

    /// Case-insensitive lookup by code.
    pub fn from_code(code: &str) -> Option<Currency> {
        match code.to_lowercase().as_str() {
            "brl" => Some(Currency::Brl),
            "usd" => Some(Currency::Usd),
            _ => None,
        }
    }
}

/// Price provider.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum PriceSource {
    Binance,
    #[default]
    Coingecko,
}

impl PriceSource {
    /// Lower-case name.
    pub fn name(self) -> &'static str {
        match self {
            PriceSource::Binance => "binance",
            PriceSource::Coingecko => "coingecko",
        }
    }
}

/// Currency and source the user picked.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct PriceServiceConfig {
    pub currency: Currency,
    pub price_source: PriceSource,
}

/// Candle interval for Binance klines.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum KlineInterval {
    OneHour,
    FourHours,
    OneDay,
    OneWeek,
    OneMonth,
}

impl KlineInterval {
    /// Binance interval string.
    pub fn value(self) -> &'static str {
        match self {
            KlineInterval::OneHour => "1h",
            KlineInterval::FourHours => "4h",
            KlineInterval::OneDay => "1d",
            KlineInterval::OneWeek => "1w",
            KlineInterval::OneMonth => "1M",
        }
    }
}

/// The oldest a price may be to convert a fiat amount. An older price is stale: the UI may still
/// show it, with its age. Same rule as the app's conversion quotes (`maxConversionQuoteAge`).
pub const MAX_PRICE_AGE_MS: u64 = 5 * 60_000;

/// How far ahead of the clock a price's time may be. Further ahead, the clock moved back or the
/// time is wrong, so the price is stale too.
pub const MAX_PRICE_CLOCK_SKEW_MS: u64 = 60_000;

/// True for a usable price: finite and above zero. Zero, negative, NaN and infinite prices mean
/// "no price".
pub fn is_valid_price(price: f64) -> bool {
    price.is_finite() && price > 0.0
}

/// True if a price fetched at `fetched_at_ms` is too old at `now_ms` to convert money, or too far
/// in the future.
pub fn is_stale_price(fetched_at_ms: i64, now_ms: u64) -> bool {
    let age = i128::from(now_ms) - i128::from(fetched_at_ms);
    age > i128::from(MAX_PRICE_AGE_MS) || age < -i128::from(MAX_PRICE_CLOCK_SKEW_MS)
}

/// `1 / price` for the inverted pairs. `None` unless both the price and its inverse are usable,
/// so the division never sees zero and never yields an infinite price.
pub(crate) fn inverse_price(price: f64) -> Option<f64> {
    if !is_valid_price(price) {
        return None;
    }
    let inverse = 1.0 / price;
    is_valid_price(inverse).then_some(inverse)
}

/// Where a [`TimedPrice`] came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PriceOrigin {
    /// Fetched from a price source just now.
    Live,
    /// Read back from the cache. Its time is when it was fetched.
    Cache,
}

/// A price with the time it was fetched.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TimedPrice {
    pub price: f64,
    /// Milliseconds since the Unix epoch.
    pub fetched_at_ms: u64,
    pub origin: PriceOrigin,
}

impl TimedPrice {
    /// Age at `now_ms`. A time in the future gives 0.
    pub fn age_ms(&self, now_ms: u64) -> u64 {
        now_ms.saturating_sub(self.fetched_at_ms)
    }

    /// True if the price may no longer convert money at `now_ms` (see [`is_stale_price`]).
    pub fn is_stale(&self, now_ms: u64) -> bool {
        is_stale_price(i64::try_from(self.fetched_at_ms).unwrap_or(i64::MAX), now_ms)
    }
}

/// Price of one asset in a fiat currency.
pub trait PriceService: MaybeSend + MaybeSync {
    /// Default currency of the service.
    fn currency(&self) -> Currency;

    /// Price of one whole unit of `asset`. `None` means no price is known.
    /// `currency` overrides the default currency.
    fn get_coin_price(
        &self,
        asset: Asset,
        currency: Option<Currency>,
    ) -> impl Future<Output = Result<Option<f64>>> + MaybeSend;

    /// [`Self::get_coin_price`] with the time the price was fetched. A live price gets `now_ms`;
    /// a cache answers with the time it stored. A price that is not usable gives `None`.
    fn get_coin_quote(
        &self,
        asset: Asset,
        currency: Option<Currency>,
        now_ms: u64,
    ) -> impl Future<Output = Result<Option<TimedPrice>>> + MaybeSend {
        let price = self.get_coin_price(asset, currency);
        async move {
            Ok(price.await?.filter(|p| is_valid_price(*p)).map(|price| TimedPrice {
                price,
                fetched_at_ms: now_ms,
                origin: PriceOrigin::Live,
            }))
        }
    }
}

impl<T: PriceService + ?Sized> PriceService for std::sync::Arc<T> {
    fn currency(&self) -> Currency {
        (**self).currency()
    }
    fn get_coin_price(
        &self,
        asset: Asset,
        currency: Option<Currency>,
    ) -> impl Future<Output = Result<Option<f64>>> + MaybeSend {
        (**self).get_coin_price(asset, currency)
    }
    fn get_coin_quote(
        &self,
        asset: Asset,
        currency: Option<Currency>,
        now_ms: u64,
    ) -> impl Future<Output = Result<Option<TimedPrice>>> + MaybeSend {
        (**self).get_coin_quote(asset, currency, now_ms)
    }
}

/// Fixed prices for the pairs that need no request: DePix/BRL and USDT/USD are 1.0.
pub(crate) fn pegged_price(asset: Asset, currency: Currency) -> Option<f64> {
    match (asset, currency) {
        (Asset::Depix, Currency::Brl) | (Asset::Usdt, Currency::Usd) => Some(1.0),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn currency_codes() {
        assert_eq!(Currency::from_code("BRL"), Some(Currency::Brl));
        assert_eq!(Currency::from_code("usd"), Some(Currency::Usd));
        assert_eq!(Currency::from_code("eur"), None);
        assert_eq!(Currency::Brl.symbol(), "R$");
        assert_eq!(serde_json::to_string(&Currency::Usd).unwrap(), "\"usd\"");
        assert_eq!(KlineInterval::OneMonth.value(), "1M");
        assert_eq!(pegged_price(Asset::Depix, Currency::Brl), Some(1.0));
        assert_eq!(pegged_price(Asset::Depix, Currency::Usd), None);
    }

    #[test]
    fn only_finite_positive_prices_are_usable() {
        assert!(is_valid_price(5.4));
        assert!(is_valid_price(f64::MIN_POSITIVE));
        for bad in [0.0, -0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            assert!(!is_valid_price(bad), "{bad}");
            assert_eq!(inverse_price(bad), None, "{bad}");
        }
        assert_eq!(inverse_price(4.0), Some(0.25));
        // The inverse of a tiny price is infinite.
        assert_eq!(inverse_price(1e-320), None);
    }

    #[test]
    fn stale_after_five_minutes_or_a_minute_ahead() {
        const T: i64 = 1_759_686_400_000;
        let now = |offset: i64| (T + offset) as u64;
        assert!(!is_stale_price(T, now(0)));
        assert!(!is_stale_price(T, now(MAX_PRICE_AGE_MS as i64)));
        assert!(is_stale_price(T, now(MAX_PRICE_AGE_MS as i64 + 1)));
        assert!(!is_stale_price(T, now(-(MAX_PRICE_CLOCK_SKEW_MS as i64))));
        assert!(is_stale_price(T, now(-(MAX_PRICE_CLOCK_SKEW_MS as i64) - 1)));
        assert!(is_stale_price(i64::MIN, u64::MAX));
        assert!(is_stale_price(i64::MAX, 0));
        let timed = TimedPrice { price: 1.0, fetched_at_ms: T as u64, origin: PriceOrigin::Live };
        assert_eq!((timed.age_ms(now(1_500)), timed.age_ms(now(-1))), (1_500, 0));
        assert!(!timed.is_stale(now(MAX_PRICE_AGE_MS as i64)));
        assert!(timed.is_stale(now(MAX_PRICE_AGE_MS as i64 + 1)));
    }

    /// Answers one fixed price through the trait's own quote.
    #[cfg(not(target_arch = "wasm32"))]
    struct FixedPrice(f64);

    #[cfg(not(target_arch = "wasm32"))]
    impl PriceService for FixedPrice {
        fn currency(&self) -> Currency {
            Currency::Brl
        }
        fn get_coin_price(
            &self,
            _: Asset,
            _: Option<Currency>,
        ) -> impl Future<Output = Result<Option<f64>>> + MaybeSend {
            std::future::ready(Ok(Some(self.0)))
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    #[test]
    fn a_live_quote_is_stamped_now_and_never_unusable() {
        use crate::testing::block_on;
        let quote = block_on(FixedPrice(5.4).get_coin_quote(Asset::Usdt, None, 42)).unwrap();
        assert_eq!(quote, Some(TimedPrice { price: 5.4, fetched_at_ms: 42, origin: PriceOrigin::Live }));
        for bad in [0.0, -1.0, f64::NAN, f64::INFINITY] {
            let svc = std::sync::Arc::new(FixedPrice(bad));
            assert_eq!(block_on(svc.get_coin_quote(Asset::Usdt, None, 42)).unwrap(), None, "{bad}");
        }
    }
}
