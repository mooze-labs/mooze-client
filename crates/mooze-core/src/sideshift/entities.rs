//! Wire types of the backend `/sideshift/*` routes (`openapi.json`).
//!
//! Shift records and every request body are snake_case. Pair and quote
//! replies keep SideShift's camelCase. Request bodies are refused by the
//! backend when they carry an unknown field, so these types serialize
//! exactly the documented fields.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::Value;

use super::networks::StableAsset;

/// Whether SideShift lets the user create shifts from where they are.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct SideshiftPermissions {
    pub create_shift: bool,
}

/// A `/coins` flag: every network (`true`/`false`) or a list of networks.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum NetworkFlag {
    All(bool),
    Networks(Vec<String>),
}

impl Default for NetworkFlag {
    fn default() -> Self {
        NetworkFlag::All(false)
    }
}

impl NetworkFlag {
    /// True if the flag is set for `network`. Ids compare without case.
    pub fn applies_to(&self, network: &str) -> bool {
        match self {
            NetworkFlag::All(set) => *set,
            NetworkFlag::Networks(list) => list.iter().any(|n| n.eq_ignore_ascii_case(network)),
        }
    }
}

/// Token contract of a coin on one network.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct TokenDetails {
    #[serde(default, rename = "contractAddress")]
    pub contract_address: Option<String>,
    #[serde(default)]
    pub decimals: Option<u32>,
}

/// One coin of `GET /sideshift/coins`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SideshiftCoin {
    pub coin: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub networks: Vec<String>,
    #[serde(default, rename = "fixedOnly")]
    pub fixed_only: NetworkFlag,
    #[serde(default, rename = "depositVariableOnly")]
    pub deposit_variable_only: NetworkFlag,
    #[serde(default, rename = "settleVariableOnly")]
    pub settle_variable_only: NetworkFlag,
    #[serde(default, rename = "depositOffline")]
    pub deposit_offline: NetworkFlag,
    #[serde(default, rename = "settleOffline")]
    pub settle_offline: NetworkFlag,
    #[serde(default, rename = "networksWithMemo")]
    pub networks_with_memo: Vec<String>,
    #[serde(default, rename = "tokenDetails")]
    pub token_details: BTreeMap<String, TokenDetails>,
}

impl SideshiftCoin {
    /// True if the coin is listed on `network`.
    pub fn has_network(&self, network: &str) -> bool {
        self.networks.iter().any(|n| n.eq_ignore_ascii_case(network))
    }

    /// True if a transfer on `network` needs a memo.
    pub fn needs_memo(&self, network: &str) -> bool {
        self.networks_with_memo.iter().any(|n| n.eq_ignore_ascii_case(network))
    }
}

/// Rate and limits of a pair, `GET /sideshift/pair/{from}/{to}`. Amounts are
/// decimal strings in whole units of the deposit coin.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SideshiftPair {
    pub min: String,
    pub max: String,
    pub rate: String,
    pub deposit_coin: String,
    pub settle_coin: String,
    pub deposit_network: String,
    pub settle_network: String,
}

/// A fixed-rate quote, valid until `expires_at` (15 minutes).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SideshiftQuote {
    pub id: String,
    pub created_at: String,
    pub expires_at: String,
    pub deposit_coin: String,
    pub settle_coin: String,
    pub deposit_network: String,
    pub settle_network: String,
    pub deposit_amount: String,
    pub settle_amount: String,
    pub rate: String,
}

/// Fixed rate (quote first, exact deposit) or variable rate (any amount
/// between the limits, market rate when the deposit arrives).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ShiftType {
    Fixed,
    Variable,
}

/// Status of a shift, as the backend reports it.
///
/// `Creating`, `Rejected` and `Uncertain` are backend states before
/// SideShift returned an id. The others mirror SideShift. A status this
/// version does not know reads as [`ShiftStatus::Unknown`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ShiftStatus {
    Creating,
    Rejected,
    Uncertain,
    /// No deposit seen yet.
    Waiting,
    /// Deposit seen, waiting for its confirmation. The rate is locked.
    Pending,
    /// Deposit confirmed.
    Processing,
    /// Held for human review at SideShift.
    Review,
    /// Settlement sent, waiting for one confirmation.
    Settling,
    /// Settlement confirmed on the destination network.
    Settled,
    /// A refund is due; SideShift needs a refund address.
    Refund,
    Refunding,
    Refunded,
    /// Ended without a deposit.
    Expired,
    /// More than one deposit; see `deposits`.
    Multiple,
    Unknown,
}

impl ShiftStatus {
    /// Every status, in declaration order.
    pub const ALL: [ShiftStatus; 15] = [
        ShiftStatus::Creating,
        ShiftStatus::Rejected,
        ShiftStatus::Uncertain,
        ShiftStatus::Waiting,
        ShiftStatus::Pending,
        ShiftStatus::Processing,
        ShiftStatus::Review,
        ShiftStatus::Settling,
        ShiftStatus::Settled,
        ShiftStatus::Refund,
        ShiftStatus::Refunding,
        ShiftStatus::Refunded,
        ShiftStatus::Expired,
        ShiftStatus::Multiple,
        ShiftStatus::Unknown,
    ];

    /// API string.
    pub fn as_str(self) -> &'static str {
        match self {
            ShiftStatus::Creating => "creating",
            ShiftStatus::Rejected => "rejected",
            ShiftStatus::Uncertain => "uncertain",
            ShiftStatus::Waiting => "waiting",
            ShiftStatus::Pending => "pending",
            ShiftStatus::Processing => "processing",
            ShiftStatus::Review => "review",
            ShiftStatus::Settling => "settling",
            ShiftStatus::Settled => "settled",
            ShiftStatus::Refund => "refund",
            ShiftStatus::Refunding => "refunding",
            ShiftStatus::Refunded => "refunded",
            ShiftStatus::Expired => "expired",
            ShiftStatus::Multiple => "multiple",
            ShiftStatus::Unknown => "unknown",
        }
    }

    /// Parses an API string; anything else is [`ShiftStatus::Unknown`].
    pub fn from_api_str(value: &str) -> Self {
        ShiftStatus::ALL.into_iter().find(|s| s.as_str() == value).unwrap_or(ShiftStatus::Unknown)
    }

    /// No later update can change the outcome: settled, refunded, or
    /// rejected before SideShift created anything.
    pub fn is_final(self) -> bool {
        matches!(self, ShiftStatus::Settled | ShiftStatus::Refunded | ShiftStatus::Rejected)
    }
}

impl Serialize for ShiftStatus {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(self.as_str())
    }
}

impl<'de> Deserialize<'de> for ShiftStatus {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let value = String::deserialize(deserializer)?;
        Ok(ShiftStatus::from_api_str(&value))
    }
}

/// A shift as the backend stores it (`SideshiftShift` in `openapi.json`).
///
/// Amounts are decimal strings in whole units. Times are RFC 3339 strings.
/// `id` is the Mooze id; `provider_id` and `order_url` open the SideShift
/// order page, where anyone can set the refund address of a shift that has
/// none: never log or show them. [`fmt::Debug`] leaves them and the
/// addresses out.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SideshiftShift {
    pub id: String,
    #[serde(default)]
    pub provider_id: Option<String>,
    #[serde(rename = "type")]
    pub shift_type: ShiftType,
    pub status: ShiftStatus,
    #[serde(default)]
    pub quote_id: Option<String>,
    #[serde(default)]
    pub deposit_coin: Option<String>,
    #[serde(default)]
    pub deposit_network: Option<String>,
    #[serde(default)]
    pub settle_coin: Option<String>,
    #[serde(default)]
    pub settle_network: Option<String>,
    pub settle_address: String,
    #[serde(default)]
    pub settle_memo: Option<String>,
    #[serde(default)]
    pub refund_address: Option<String>,
    #[serde(default)]
    pub refund_memo: Option<String>,
    /// Where to send the deposit. `None` until the shift exists, and again
    /// once SideShift releases the address (60 days, 40 for EVM tokens).
    #[serde(default)]
    pub deposit_address: Option<String>,
    /// Must go with the deposit when present.
    #[serde(default)]
    pub deposit_memo: Option<String>,
    #[serde(default)]
    pub deposit_min: Option<String>,
    #[serde(default)]
    pub deposit_max: Option<String>,
    /// Fixed: the exact amount to send. Variable: the amount received.
    #[serde(default)]
    pub deposit_amount: Option<String>,
    #[serde(default)]
    pub settle_amount: Option<String>,
    #[serde(default)]
    pub rate: Option<String>,
    #[serde(default)]
    pub settle_coin_network_fee: Option<String>,
    #[serde(default)]
    pub network_fee_usd: Option<String>,
    /// Problem SideShift reports, for example `incorrect amount`.
    #[serde(default)]
    pub issue: Option<String>,
    /// Backend or provider code of a rejected or uncertain shift.
    #[serde(default)]
    pub failure_code: Option<String>,
    #[serde(default)]
    pub expires_at: Option<String>,
    #[serde(default)]
    pub deposit_hash: Option<String>,
    /// Settlement or refund transaction.
    #[serde(default)]
    pub settle_hash: Option<String>,
    #[serde(default)]
    pub deposit_received_at: Option<String>,
    #[serde(default)]
    pub deposits: Option<Vec<Value>>,
    #[serde(default)]
    pub order_url: Option<String>,
    pub created_at: String,
    pub updated_at: String,
}

impl fmt::Debug for SideshiftShift {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SideshiftShift")
            .field("id", &self.id)
            .field("shift_type", &self.shift_type)
            .field("status", &self.status)
            .field("deposit", &(&self.deposit_coin, &self.deposit_network))
            .field("settle", &(&self.settle_coin, &self.settle_network))
            .field("deposit_amount", &self.deposit_amount)
            .field("settle_amount", &self.settle_amount)
            .field("issue", &self.issue)
            .field("failure_code", &self.failure_code)
            .field("expires_at", &self.expires_at)
            .field("updated_at", &self.updated_at)
            .finish_non_exhaustive()
    }
}

/// The amount a quote fixes: what the user sends, or what arrives.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum QuoteAmount {
    Deposit(String),
    Settle(String),
}

/// Body of `POST /sideshift/quotes`. Exactly one amount is set.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct NewQuoteRequest {
    pub deposit_coin: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deposit_network: Option<String>,
    pub settle_coin: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settle_network: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deposit_amount: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settle_amount: Option<String>,
}

impl NewQuoteRequest {
    /// Quote between two stablecoin assets.
    pub fn between(from: StableAsset, to: StableAsset, amount: QuoteAmount) -> Self {
        let (deposit_amount, settle_amount) = match amount {
            QuoteAmount::Deposit(a) => (Some(a), None),
            QuoteAmount::Settle(a) => (None, Some(a)),
        };
        Self {
            deposit_coin: from.sideshift_coin().to_owned(),
            deposit_network: Some(from.network.sideshift_id().to_owned()),
            settle_coin: to.sideshift_coin().to_owned(),
            settle_network: Some(to.network.sideshift_id().to_owned()),
            deposit_amount,
            settle_amount,
        }
    }
}

/// Body of `POST /sideshift/shifts`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct NewShiftRequest {
    #[serde(rename = "type")]
    pub shift_type: ShiftType,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub quote_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deposit_coin: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub deposit_network: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settle_coin: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settle_network: Option<String>,
    pub settle_address: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub settle_memo: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub refund_address: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub refund_memo: Option<String>,
}

impl NewShiftRequest {
    /// Fixed shift of an accepted quote.
    pub fn fixed(
        quote_id: impl Into<String>,
        settle_address: impl Into<String>,
        refund_address: Option<String>,
    ) -> Self {
        Self {
            shift_type: ShiftType::Fixed,
            quote_id: Some(quote_id.into()),
            deposit_coin: None,
            deposit_network: None,
            settle_coin: None,
            settle_network: None,
            settle_address: settle_address.into(),
            settle_memo: None,
            refund_address,
            refund_memo: None,
        }
    }

    /// Variable shift between two stablecoin assets.
    pub fn variable(
        from: StableAsset,
        to: StableAsset,
        settle_address: impl Into<String>,
        refund_address: Option<String>,
    ) -> Self {
        Self {
            shift_type: ShiftType::Variable,
            quote_id: None,
            deposit_coin: Some(from.sideshift_coin().to_owned()),
            deposit_network: Some(from.network.sideshift_id().to_owned()),
            settle_coin: Some(to.sideshift_coin().to_owned()),
            settle_network: Some(to.network.sideshift_id().to_owned()),
            settle_address: settle_address.into(),
            settle_memo: None,
            refund_address,
            refund_memo: None,
        }
    }

    /// Same request with a settle memo (networks in `networksWithMemo`).
    pub fn with_settle_memo(mut self, memo: Option<String>) -> Self {
        self.settle_memo = memo;
        self
    }
}

/// Body of `POST /sideshift/shifts/{id}/refund-address`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RefundAddressRequest {
    pub address: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub memo: Option<String>,
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::sideshift::networks::{StableNetwork, USDT_LIQUID};
    use serde_json::json;

    /// A shift as the backend returns it after a send-side creation.
    pub(crate) fn shift_json() -> Value {
        json!({
            "id": "6f1c3a4e-1b2c-4d5e-8f90-123456789abc",
            "provider_id": "c3a4e1b2c4d5",
            "type": "fixed",
            "status": "waiting",
            "quote_id": "q-1",
            "deposit_coin": "USDT",
            "deposit_network": "liquid",
            "settle_coin": "USDT",
            "settle_network": "tron",
            "settle_address": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
            "settle_memo": null,
            "refund_address": "lq1-refund",
            "refund_memo": null,
            "deposit_address": "lq1-deposit",
            "deposit_memo": null,
            "deposit_min": "100.5",
            "deposit_max": "100.5",
            "deposit_amount": "100.5",
            "settle_amount": "96.7",
            "rate": "0.9622",
            "settle_coin_network_fee": "1.2",
            "network_fee_usd": "1.2",
            "issue": null,
            "failure_code": null,
            "expires_at": "2026-12-05T02:15:00.000Z",
            "deposit_hash": null,
            "settle_hash": null,
            "deposit_received_at": null,
            "deposits": null,
            "order_url": "https://sideshift.ai/orders/c3a4e1b2c4d5",
            "created_at": "2026-12-05T02:00:00Z",
            "updated_at": "2026-12-05T02:00:00Z"
        })
    }

    #[test]
    fn a_backend_shift_parses_and_debug_hides_the_order_reference() {
        let shift: SideshiftShift = serde_json::from_value(shift_json()).unwrap();
        assert_eq!(shift.status, ShiftStatus::Waiting);
        assert_eq!(shift.shift_type, ShiftType::Fixed);
        assert_eq!(shift.deposit_amount.as_deref(), Some("100.5"));
        let debug = format!("{shift:?}");
        assert!(!debug.contains("c3a4e1b2c4d5"), "{debug}");
        assert!(!debug.contains("lq1-deposit"), "{debug}");
        assert!(!debug.contains("TR7NHq"), "{debug}");
        assert!(debug.contains("Waiting"), "{debug}");
    }

    #[test]
    fn statuses_round_trip_and_unknown_ones_do_not_break_parsing() {
        for status in ShiftStatus::ALL {
            let text = serde_json::to_value(status).unwrap();
            assert_eq!(serde_json::from_value::<ShiftStatus>(text).unwrap(), status);
        }
        let mut raw = shift_json();
        raw["status"] = json!("teleporting");
        let shift: SideshiftShift = serde_json::from_value(raw).unwrap();
        assert_eq!(shift.status, ShiftStatus::Unknown);
        assert!(
            ShiftStatus::Settled.is_final() && ShiftStatus::Refunded.is_final() && ShiftStatus::Rejected.is_final()
        );
        assert!(!ShiftStatus::Expired.is_final(), "a late deposit can still arrive");
        assert!(!ShiftStatus::Refund.is_final());
    }

    #[test]
    fn coins_read_both_flag_forms() {
        let coin: SideshiftCoin = serde_json::from_value(json!({
            "coin": "USDT", "name": "Tether",
            "networks": ["liquid", "tron", "ton"],
            "fixedOnly": false,
            "depositVariableOnly": ["hyperevm"],
            "settleVariableOnly": false,
            "depositOffline": ["tron"],
            "settleOffline": true,
            "networksWithMemo": ["ton"],
            "tokenDetails": {"tron": {"contractAddress": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", "decimals": 6}}
        }))
        .unwrap();
        assert!(coin.has_network("TRON"));
        assert!(coin.needs_memo("ton") && !coin.needs_memo("tron"));
        assert!(coin.deposit_offline.applies_to("tron") && !coin.deposit_offline.applies_to("liquid"));
        assert!(coin.settle_offline.applies_to("liquid"));
        assert!(!coin.fixed_only.applies_to("liquid"));
        assert_eq!(coin.token_details["tron"].decimals, Some(6));

        let bare: SideshiftCoin = serde_json::from_value(json!({"coin": "BTC"})).unwrap();
        assert_eq!(bare.fixed_only, NetworkFlag::All(false));
    }

    #[test]
    fn requests_serialize_only_documented_fields() {
        let polygon = StableAsset::usdt(StableNetwork::Polygon);
        let quote = NewQuoteRequest::between(USDT_LIQUID, polygon, QuoteAmount::Deposit("50".into()));
        assert_eq!(
            serde_json::to_value(&quote).unwrap(),
            json!({"deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDT0",
                   "settle_network": "polygon", "deposit_amount": "50"})
        );
        let fixed = NewShiftRequest::fixed("q-1", "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", Some("lq1-refund".into()));
        assert_eq!(
            serde_json::to_value(&fixed).unwrap(),
            json!({"type": "fixed", "quote_id": "q-1", "settle_address": "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
                   "refund_address": "lq1-refund"})
        );
        let ton = StableAsset::usdt(StableNetwork::Ton);
        let variable = NewShiftRequest::variable(ton, USDT_LIQUID, "lq1-own", None).with_settle_memo(None);
        assert_eq!(
            serde_json::to_value(&variable).unwrap(),
            json!({"type": "variable", "deposit_coin": "USDT", "deposit_network": "ton", "settle_coin": "USDT",
                   "settle_network": "liquid", "settle_address": "lq1-own"})
        );
        let usdc = NewQuoteRequest::between(
            USDT_LIQUID,
            StableAsset::usdc(StableNetwork::Stellar),
            QuoteAmount::Settle("25".into()),
        );
        assert_eq!(
            serde_json::to_value(&usdc).unwrap(),
            json!({"deposit_coin": "USDT", "deposit_network": "liquid", "settle_coin": "USDC",
                   "settle_network": "stellar", "settle_amount": "25"})
        );
        let refund = RefundAddressRequest { address: "T…".into(), memo: None };
        assert_eq!(serde_json::to_value(&refund).unwrap(), json!({"address": "T…"}));
    }
}
