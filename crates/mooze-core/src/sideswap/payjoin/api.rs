//! Wire types of SideSwap's `POST /payjoin`, as SideSwap's own client
//! (`sideswap_payjoin::server_api`) sends and reads them.
//!
//! One route takes every call: the top-level key of the body names it
//! (`accepted_assets`, `start`, `sign`) and the reply carries the same key.
//! A refusal is HTTP 400 with `{"error": "..."}`. The elements types keep
//! SideSwap's own encoding, blinding factors included.

use lwk_wollet::elements::confidential::{AssetBlindingFactor, ValueBlindingFactor};
use lwk_wollet::elements::secp256k1_zkp::{Generator, PedersenCommitment};
use lwk_wollet::elements::{Address, AssetId, Script, Txid};
use serde::{Deserialize, Serialize};

/// Body of `accepted_assets`: no field.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AcceptedAssetsRequest {}

/// The assets SideSwap takes its fee in.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AcceptedAssetsResponse {
    pub accepted_asset: Vec<AcceptedAsset>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AcceptedAsset {
    pub asset_id: AssetId,
}

/// Body of `start`: the asset the fee is paid in.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct StartRequest {
    pub asset_id: AssetId,
    pub user_agent: String,
    pub api_key: Option<String>,
}

/// One L-BTC coin SideSwap offers to pay the network fee, with what the
/// wallet needs to blind the transaction around it.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServerUtxo {
    pub txid: Txid,
    pub vout: u32,
    pub script_pub_key: Script,
    pub asset_id: AssetId,
    pub value: u64,
    pub asset_bf: AssetBlindingFactor,
    pub value_bf: ValueBlindingFactor,
    pub asset_commitment: Generator,
    pub value_commitment: PedersenCommitment,
}

/// SideSwap's offer for one PayJoin order.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StartResponse {
    pub order_id: String,
    /// When the order expires, in ms since the Unix epoch.
    pub expires_at: u64,
    /// Indicative price of one L-BTC in the fee asset.
    pub price: f64,
    /// Fixed part of the fee, in base units of the fee asset.
    pub fixed_fee: u64,
    /// Confidential address of the fee output, in the fee asset.
    pub fee_address: Address,
    /// Confidential address of the L-BTC change of SideSwap's coins.
    pub change_address: Address,
    pub utxos: Vec<ServerUtxo>,
}

/// Body of `sign`: the order and the unsigned PSET, base64.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SignRequest {
    pub order_id: String,
    pub pset: String,
}

/// The PSET with SideSwap's inputs signed, base64.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SignResponse {
    pub pset: String,
}

/// A call to `POST /payjoin`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Request {
    AcceptedAssets(AcceptedAssetsRequest),
    Start(StartRequest),
    Sign(SignRequest),
}

/// The reply to a [`Request`], under the same key.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
#[allow(clippy::large_enum_variant)]
pub enum Response {
    AcceptedAssets(AcceptedAssetsResponse),
    Start(StartResponse),
    Sign(SignResponse),
}

/// Body of an HTTP 400.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErrorBody {
    pub error: String,
}
