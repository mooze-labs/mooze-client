//! Pure rules of a PayJoin: the fee SideSwap takes in the sent asset, the
//! most the wallet accepts to pay, and the checks of SideSwap's offer
//! before the wallet builds anything around it.
//!
//! SideSwap names the price and the fixed fee. The wallet shows the fee
//! before the user confirms and refuses one above [`fee_cap`]: a wrong or
//! hostile price must not drain the send.

use lwk_wollet::elements::confidential::{Asset, Value};
use lwk_wollet::elements::secp256k1_zkp::{Generator, PedersenCommitment, SECP256K1};
use lwk_wollet::elements::{AssetId, OutPoint};
use serde::{Deserialize, Serialize};

use super::api::{ServerUtxo, StartResponse};
use crate::domain::AppNetwork;
use crate::domain::{DEPIX_ASSET_ID, USDT_ASSET_ID};

/// USDt on the Liquid testnet.
pub const TESTNET_USDT_ASSET_ID: &str = "b612eb46313a2cd6ebabd8b7a8eed5696e29898b87a43bff41c94f51acef9d73";

/// Least time left on an order to start building around it: the user
/// still has to confirm, and SideSwap to sign.
pub const MIN_ORDER_WINDOW_MS: u64 = 20_000;

/// Base units of one USDt or one DePix (8 decimals).
const ONE: u64 = 100_000_000;

/// Why the wallet refuses a PayJoin. Nothing is signed after any of them.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize, thiserror::Error)]
#[serde(tag = "reason", rename_all = "snake_case")]
pub enum PayjoinRejectReason {
    #[error("the asset cannot pay its fee through a PayJoin")]
    AssetNotOffered,
    #[error("the order expires too soon")]
    OrderExpired,
    #[error("the fee or change address of the order is not a confidential address of the network")]
    InvalidOrderAddress,
    #[error("the order has an unreadable price")]
    UnreadablePrice,
    #[error("the order offers no coin")]
    NoServerCoin,
    #[error("a coin of the order is not L-BTC")]
    ServerCoinNotLbtc,
    #[error("a coin of the order is not a native SegWit output")]
    ServerCoinNotP2wpkh,
    #[error("a coin of the order does not match its blinding data")]
    ServerCoinCommitmentMismatch,
    #[error("a coin of the order belongs to the wallet")]
    ServerCoinIsOurs,
    #[error("the coin of the order cannot pay the network fee")]
    ServerCoinTooSmall,
    #[error("the fee of {fee} is above the {cap} the wallet accepts")]
    FeeAboveCap { fee: u64, cap: u64 },
    #[error("the asset balance does not cover the amount and the fee")]
    InsufficientAsset,
    #[error("the built transaction does not move the wallet balance as asked")]
    UnexpectedBalanceChange,
    #[error("the signed PSET from SideSwap is unreadable")]
    ServerPsetUnreadable,
    #[error("the signed PSET from SideSwap is another transaction")]
    ServerPsetChanged,
    #[error("SideSwap did not sign its coin")]
    ServerSignatureMissing,
    #[error("SideSwap's signature of its coin does not sign the reviewed transaction with its key")]
    ServerSignatureInvalid,
    #[error("the wallet did not sign each of its coins")]
    WalletSignatureMissing,
}

impl PayjoinRejectReason {
    /// The reason as the hosts read it, in snake case: the end of the
    /// message of [`crate::Error::PayjoinRejected`].
    pub fn code(&self) -> &'static str {
        match self {
            Self::AssetNotOffered => "asset_not_offered",
            Self::OrderExpired => "order_expired",
            Self::InvalidOrderAddress => "invalid_order_address",
            Self::UnreadablePrice => "unreadable_price",
            Self::NoServerCoin => "no_server_coin",
            Self::ServerCoinNotLbtc => "server_coin_not_lbtc",
            Self::ServerCoinNotP2wpkh => "server_coin_not_p2wpkh",
            Self::ServerCoinCommitmentMismatch => "server_coin_commitment_mismatch",
            Self::ServerCoinIsOurs => "server_coin_is_ours",
            Self::ServerCoinTooSmall => "server_coin_too_small",
            Self::FeeAboveCap { .. } => "fee_above_cap",
            Self::InsufficientAsset => "insufficient_asset",
            Self::UnexpectedBalanceChange => "unexpected_balance_change",
            Self::ServerPsetUnreadable => "server_pset_unreadable",
            Self::ServerPsetChanged => "server_pset_changed",
            Self::ServerSignatureMissing => "server_signature_missing",
            Self::ServerSignatureInvalid => "server_signature_invalid",
            Self::WalletSignatureMissing => "wallet_signature_missing",
        }
    }
}

type Check<T> = std::result::Result<T, PayjoinRejectReason>;

/// The assets the wallet pays a PayJoin fee in on `network`, and the most
/// it accepts to pay for one send, in base units. SideSwap's usual fee is
/// about 0.1 USDt; the caps leave room and stop a wrong price.
pub fn fee_cap(network: AppNetwork, asset: &AssetId) -> Option<u64> {
    let asset = asset.to_string();
    match network {
        AppNetwork::Mainnet if asset == USDT_ASSET_ID => Some(ONE),
        // About the same in BRL.
        AppNetwork::Mainnet if asset == DEPIX_ASSET_ID => Some(6 * ONE),
        AppNetwork::Testnet if asset == TESTNET_USDT_ASSET_ID => Some(ONE),
        _ => None,
    }
}

/// The fee SideSwap takes in the asset for a transaction whose network fee
/// is `network_fee_sat`: `network_fee * price + fixed_fee`, rounded up so
/// it is never below SideSwap's own minimum. `None` when the price is not
/// a positive finite number or the result overflows.
pub fn asset_fee(network_fee_sat: u64, price: f64, fixed_fee: u64) -> Option<u64> {
    if !price.is_finite() || price <= 0.0 {
        return None;
    }
    let variable = (network_fee_sat as f64 * price).ceil();
    if !variable.is_finite() || variable >= u64::MAX as f64 {
        return None;
    }
    (variable as u64).checked_add(fixed_fee)
}

/// What the wallet must know of the order to build around it.
#[derive(Debug, Clone, PartialEq)]
pub struct CheckedOrder {
    /// The coin the transaction spends: the largest the order offers.
    pub coin: ServerUtxo,
    pub price: f64,
    pub fixed_fee: u64,
    pub expires_at_ms: u64,
}

/// What the order is checked against.
pub struct OrderContext<'a> {
    pub network: AppNetwork,
    /// The policy asset (L-BTC) of the network.
    pub policy_asset: AssetId,
    /// True for a coin of the wallet: an order that offers one could make
    /// the wallet sign it away as SideSwap's.
    pub is_ours: &'a dyn Fn(&OutPoint, &lwk_wollet::elements::Script) -> bool,
    pub now_ms: u64,
}

/// Checks SideSwap's offer and picks the coin to spend, as SideSwap's own
/// client does: the largest one.
///
/// Each coin must be L-BTC on a native SegWit script that is not the
/// wallet's, with commitments that match its blinding data: the wallet
/// blinds the transaction with that data, and a coin of its own would be
/// signed by the wallet and its change paid to SideSwap.
pub fn check_order(order: &StartResponse, ctx: &OrderContext<'_>) -> Check<CheckedOrder> {
    if order.expires_at < ctx.now_ms.saturating_add(MIN_ORDER_WINDOW_MS) {
        return Err(PayjoinRejectReason::OrderExpired);
    }
    let params = crate::payment_request::liquid_params(ctx.network);
    for address in [&order.fee_address, &order.change_address] {
        if !address.is_blinded() || address.params != params {
            return Err(PayjoinRejectReason::InvalidOrderAddress);
        }
    }
    if !order.price.is_finite() || order.price <= 0.0 {
        return Err(PayjoinRejectReason::UnreadablePrice);
    }
    for coin in &order.utxos {
        check_coin(coin, ctx)?;
    }
    let coin = order.utxos.iter().max_by_key(|c| c.value).ok_or(PayjoinRejectReason::NoServerCoin)?;
    Ok(CheckedOrder {
        coin: coin.clone(),
        price: order.price,
        fixed_fee: order.fixed_fee,
        expires_at_ms: order.expires_at,
    })
}

fn check_coin(coin: &ServerUtxo, ctx: &OrderContext<'_>) -> Check<()> {
    if coin.asset_id != ctx.policy_asset {
        return Err(PayjoinRejectReason::ServerCoinNotLbtc);
    }
    if !coin.script_pub_key.is_v0_p2wpkh() {
        return Err(PayjoinRejectReason::ServerCoinNotP2wpkh);
    }
    if (ctx.is_ours)(&OutPoint::new(coin.txid, coin.vout), &coin.script_pub_key) {
        return Err(PayjoinRejectReason::ServerCoinIsOurs);
    }
    let (asset, value) = commitments(coin);
    if asset != Asset::Confidential(coin.asset_commitment) || value != Value::Confidential(coin.value_commitment) {
        return Err(PayjoinRejectReason::ServerCoinCommitmentMismatch);
    }
    Ok(())
}

/// The commitments of `coin` rebuilt from its asset, value and blinding
/// factors.
pub fn commitments(coin: &ServerUtxo) -> (Asset, Value) {
    let generator = Generator::new_blinded(SECP256K1, coin.asset_id.into_tag(), coin.asset_bf.into_inner());
    let value = PedersenCommitment::new(SECP256K1, coin.value, coin.value_bf.into_inner(), generator);
    (Asset::Confidential(generator), Value::Confidential(value))
}

/// The fee the order takes for `network_fee_sat`, refused above the cap.
pub fn capped_asset_fee(
    network: AppNetwork,
    asset: &AssetId,
    order: &CheckedOrder,
    network_fee_sat: u64,
) -> Check<u64> {
    let cap = fee_cap(network, asset).ok_or(PayjoinRejectReason::AssetNotOffered)?;
    if network_fee_sat >= order.coin.value {
        return Err(PayjoinRejectReason::ServerCoinTooSmall);
    }
    let fee = asset_fee(network_fee_sat, order.price, order.fixed_fee).ok_or(PayjoinRejectReason::UnreadablePrice)?;
    if fee > cap {
        return Err(PayjoinRejectReason::FeeAboveCap { fee, cap });
    }
    Ok(fee)
}
