//! A send whose network fee SideSwap pays: a PayJoin (`sideswap::payjoin`).
//!
//! [`LiquidWallet::prepare_payjoin_draft`] builds it around a checked
//! SideSwap order. The inputs are the wallet's coins of the sent asset and
//! one L-BTC coin of SideSwap, which pays the network fee. The outputs are
//! the destination, SideSwap's fee in the asset, the L-BTC change of
//! SideSwap's coin back to SideSwap, the network fee, and the asset change
//! to a change address of the wallet. No L-BTC coin of the wallet ever
//! enters: the L-BTC change goes to SideSwap. The wallet adds the asset
//! change itself, so each output is one it named, and checks them all.
//!
//! [`LiquidWallet::begin_payjoin`] gives what goes to SideSwap's `sign`: a
//! copy without the values, proofs and key paths of the wallet's inputs.
//! [`LiquidWallet::finish_payjoin`] takes from SideSwap's answer the
//! witness of SideSwap's coin, and nothing else, once it signs the reviewed
//! transaction; then it signs the wallet's coins, journals and broadcasts.

use std::collections::HashSet;
use std::str::FromStr;

use lwk_common::Signer;
use lwk_wollet::elements::confidential::{Nonce, Value};
use lwk_wollet::elements::hashes::Hash;
use lwk_wollet::elements::pset::PartiallySignedTransaction;
use lwk_wollet::elements::secp256k1_zkp::{ecdsa, Message, PublicKey, SECP256K1};
use lwk_wollet::elements::sighash::SighashCache;
use lwk_wollet::elements::{
    Address, AssetId, EcdsaSighashType, OutPoint, PubkeyHash, Script, Transaction, TxOut, TxOutSecrets, TxOutWitness,
    WPubkeyHash,
};
use lwk_wollet::ExternalUtxo;

use super::{describe, pset_inputs, svc, LiquidDraft, LiquidSpend, LiquidWallet, CHAIN};
use crate::domain::{BroadcastResult, SendDraft, SendRequest};
use crate::ports::{Clock, KvStore};
use crate::sideswap::payjoin::rules::commitments;
use crate::sideswap::payjoin::{
    capped_asset_fee, check_order, fee_cap, CheckedOrder, OrderContext, PayjoinRejectReason, StartResponse,
};
use crate::store::operations::{OperationSummary, SendPurpose};
use crate::wallet::descriptors::liquid_signer;
use crate::wallet::fees::liquid_fee_rate;
use crate::{Error, Result};

fn reject(reason: PayjoinRejectReason) -> Error {
    Error::PayjoinRejected { reason }
}

/// Witness weight of SideSwap's P2WPKH coin: the item count, a 72-byte
/// signature and a 33-byte key, each with its length.
const P2WPKH_SATISFACTION_WEIGHT: usize = 1 + 1 + 72 + 1 + 33;

/// The weights SideSwap's own client estimates with: the fixed part, a
/// signed P2WPKH input, a confidential output. They only pick the coins
/// before the first build, which measures the real fee.
const ESTIMATE_TX_WEIGHT: usize = 222;
const ESTIMATE_INPUT_WEIGHT: usize = 275;
const ESTIMATE_OUTPUT_WEIGHT: usize = 266;
/// The destination, the asset change, SideSwap's fee and its L-BTC change.
const ESTIMATE_OUTPUTS: usize = 4;

/// Builds tried until the fee SideSwap asks for no longer moves. The weight
/// of a blinded transaction does not depend on its amounts, so the second
/// build normally settles it.
const MAX_BUILDS: usize = 3;

/// Time left on the order when a draft stops being confirmable: SideSwap
/// must still sign before it expires.
const SIGN_MARGIN_MS: u64 = 10_000;

/// What a PayJoin draft keeps for its confirmation.
#[derive(Debug, Clone)]
pub(super) struct PayjoinDraft {
    order_id: String,
    /// SideSwap's coin: where its witness goes, and what it must sign.
    server_coin: OutPoint,
    server_script: Script,
    server_value: Value,
}

/// A PayJoin draft taken for confirmation by
/// [`LiquidWallet::begin_payjoin`]: send [`Self::sideswap_pset`] to
/// SideSwap's `sign` for [`Self::order_id`], then hand its answer to
/// [`LiquidWallet::finish_payjoin`].
pub struct PendingPayjoin {
    draft: LiquidDraft,
    order_id: String,
    sideswap_pset: String,
}

impl std::fmt::Debug for PendingPayjoin {
    // The PSET names the wallet's coins and addresses: out of logs.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PendingPayjoin").field("order_id", &self.order_id).finish_non_exhaustive()
    }
}

impl PendingPayjoin {
    pub fn order_id(&self) -> &str {
        &self.order_id
    }

    /// The PSET for SideSwap, base64.
    pub fn sideswap_pset(&self) -> &str {
        &self.sideswap_pset
    }

    /// The asset the send pays in.
    pub fn asset_id(&self) -> &str {
        &self.draft.asset_id
    }
}

/// The weight-based network fee SideSwap's client estimates for
/// `wallet_inputs` coins of the wallet and one coin of SideSwap.
fn estimated_network_fee(wallet_inputs: usize) -> u64 {
    let weight =
        ESTIMATE_TX_WEIGHT + (wallet_inputs + 1) * ESTIMATE_INPUT_WEIGHT + ESTIMATE_OUTPUTS * ESTIMATE_OUTPUT_WEIGHT;
    let vsize = weight.div_ceil(4) as f64;
    (vsize * liquid_fee_rate::DEFAULT_SAT_PER_KVB / 1000.0).ceil() as u64
}

/// The coins to spend: every coin for a drain; otherwise the largest ones
/// until they cover `amount` and the fee `fee_for` gives for their count.
fn pick_coins(
    coins: &[(OutPoint, u64)],
    drain: bool,
    amount: u64,
    fee_for: &dyn Fn(usize) -> std::result::Result<u64, PayjoinRejectReason>,
) -> std::result::Result<(Vec<OutPoint>, u64), PayjoinRejectReason> {
    if drain {
        return Ok((coins.iter().map(|c| c.0).collect(), coins.iter().map(|c| c.1).sum()));
    }
    let mut picked = Vec::new();
    let mut total = 0u64;
    for (outpoint, value) in coins {
        picked.push(*outpoint);
        total = total.saturating_add(*value);
        if total >= amount.saturating_add(fee_for(picked.len())?) {
            return Ok((picked, total));
        }
    }
    Err(PayjoinRejectReason::InsufficientAsset)
}

/// SideSwap's coin as LWK takes an external coin.
fn external_utxo(order: &CheckedOrder) -> ExternalUtxo {
    let coin = &order.coin;
    let (asset, value) = commitments(coin);
    ExternalUtxo {
        outpoint: OutPoint::new(coin.txid, coin.vout),
        txout: TxOut {
            asset,
            value,
            nonce: Nonce::Null,
            script_pubkey: coin.script_pub_key.clone(),
            witness: TxOutWitness::default(),
        },
        tx: None,
        unblinded: TxOutSecrets::new(coin.asset_id, coin.asset_bf, coin.value, coin.value_bf),
        max_weight_to_satisfy: P2WPKH_SATISFACTION_WEIGHT,
    }
}

/// `pset` without what SideSwap does not need and must not learn: the
/// values, assets and proofs of the inputs, and the key paths of the
/// wallet. SideSwap's client strips the input values the same way.
fn for_sideswap(pset: &PartiallySignedTransaction) -> PartiallySignedTransaction {
    let mut copy = pset.clone();
    copy.global.xpub.clear();
    for input in copy.inputs_mut() {
        input.amount = None;
        input.asset = None;
        input.blind_value_proof = None;
        input.blind_asset_proof = None;
        input.bip32_derivation.clear();
    }
    for output in copy.outputs_mut() {
        output.bip32_derivation.clear();
    }
    copy
}

/// The txid of `pset` as it stands. An Elements txid leaves the witnesses
/// out: two PSETs with the same one are the same transaction.
fn txid_of(pset: &PartiallySignedTransaction) -> Option<lwk_wollet::elements::Txid> {
    pset.extract_tx().ok().map(|tx| tx.txid())
}

/// Checks that `witness` is a SIGHASH_ALL signature of input `index` of
/// `tx` by the key of SideSwap's coin.
fn check_server_witness(
    tx: &Transaction,
    index: usize,
    draft: &PayjoinDraft,
    witness: &[Vec<u8>],
) -> std::result::Result<(), PayjoinRejectReason> {
    let invalid = PayjoinRejectReason::ServerSignatureInvalid;
    let [sig, key] = witness else { return Err(invalid) };
    let pk = PublicKey::from_slice(key).map_err(|_| invalid.clone())?;
    if Script::new_v0_wpkh(&WPubkeyHash::hash(key)) != draft.server_script {
        return Err(invalid);
    }
    let (&hash_type, der) = sig.split_last().ok_or(invalid.clone())?;
    if u32::from(hash_type) != EcdsaSighashType::All.as_u32() {
        return Err(invalid);
    }
    let signature = ecdsa::Signature::from_der(der).map_err(|_| invalid.clone())?;
    let script_code = Script::new_p2pkh(&PubkeyHash::hash(key));
    let sighash =
        SighashCache::new(tx).segwitv0_sighash(index, &script_code, draft.server_value, EcdsaSighashType::All);
    let message = Message::from_digest(sighash.to_byte_array());
    SECP256K1.verify_ecdsa(&message, &signature, &pk).map_err(|_| invalid)
}

/// What a built PayJoin must pay, besides SideSwap's L-BTC change.
struct Expected<'a> {
    destination: &'a Address,
    own_change: &'a Address,
    asset: AssetId,
    amount: u64,
    asset_fee: u64,
    /// The asset change to the wallet; 0 for none.
    change: u64,
    network_fee: u64,
}

/// Checks that `pset` spends the picked coins and SideSwap's coin, and
/// nothing else, and that each output is one the wallet named, with its
/// amount: the destination, SideSwap's fee, SideSwap's L-BTC change, the
/// network fee and the asset change. An output beyond those, or one of
/// them missing, refuses it.
fn check_payjoin_pset(
    pset: &PartiallySignedTransaction,
    picked: &[OutPoint],
    order: &CheckedOrder,
    start: &StartResponse,
    policy: AssetId,
    e: &Expected<'_>,
) -> Result<()> {
    let unexpected = || reject(PayjoinRejectReason::UnexpectedBalanceChange);
    let server_coin = OutPoint::new(order.coin.txid, order.coin.vout);
    let inputs = pset_inputs(pset);
    let expected_inputs: HashSet<OutPoint> = picked.iter().copied().chain([server_coin]).collect();
    if inputs.len() != expected_inputs.len()
        || inputs.iter().collect::<HashSet<_>>() != expected_inputs.iter().collect()
    {
        return Err(unexpected());
    }
    let server_change = order.coin.value.checked_sub(e.network_fee).ok_or_else(unexpected)?;
    let mut outputs: Vec<(Script, AssetId, u64)> = vec![
        (e.destination.script_pubkey(), e.asset, e.amount),
        (start.fee_address.script_pubkey(), e.asset, e.asset_fee),
        (start.change_address.script_pubkey(), policy, server_change),
        (Script::new(), policy, e.network_fee),
    ];
    if e.change > 0 {
        outputs.push((e.own_change.script_pubkey(), e.asset, e.change));
    }
    if pset.outputs().len() != outputs.len() {
        return Err(unexpected());
    }
    for output in pset.outputs() {
        let found = (output.asset, output.amount);
        let (Some(asset), Some(amount)) = found else { return Err(unexpected()) };
        let at = outputs
            .iter()
            .position(|(script, a, v)| *script == output.script_pubkey && *a == asset && *v == amount)
            .ok_or_else(unexpected)?;
        outputs.swap_remove(at);
    }
    Ok(())
}

impl<K: KvStore + Clone, C: Clock> LiquidWallet<K, C> {
    /// Builds `request` for review as a PayJoin around SideSwap's `order`
    /// and keeps it as a draft. The draft says what reaches the destination,
    /// the network fee SideSwap's coin pays, and SideSwap's fee in the sent
    /// asset ([`SendDraft::asset_fee_sat`]). A drain sends the whole asset
    /// balance minus that fee.
    ///
    /// Refused with [`Error::PayjoinRejected`] when the asset has no
    /// PayJoin, the order fails its checks, the fee is above its cap, or
    /// the asset balance does not cover the amount and the fee.
    pub async fn prepare_payjoin_draft(&mut self, request: &SendRequest, order: &StartResponse) -> Result<SendDraft> {
        if request.chain != CHAIN {
            return Err(svc(format!("liquid service only handles Liquid sends (got: {})", request.chain.as_str())));
        }
        if request.subtract_fee_from_amount {
            return Err(Error::invalid("subtract_fee_from_amount is not supported; drain sends the whole balance"));
        }
        let destination = request.destination.trim();
        if destination.is_empty() {
            return Err(svc("destination is empty"));
        }
        if !request.drain && request.amount_sat == 0 {
            return Err(svc("amount must be positive"));
        }
        let asset_text = request.asset_id.clone().unwrap_or_default();
        let asset = AssetId::from_str(&asset_text).map_err(|_| reject(PayjoinRejectReason::AssetNotOffered))?;
        if fee_cap(self.network, &asset).is_none() {
            return Err(reject(PayjoinRejectReason::AssetNotOffered));
        }
        let address = Address::from_str(destination).map_err(svc)?;
        self.presync().await;

        let policy = self.wollet.policy_asset();
        let now = self.clock.now_ms();
        // In a block of its own: the check holds no reference across an
        // await, so the future stays `Send`.
        let checked = {
            let own = self.wollet.history().map_err(|e| svc(format!("lwk history failed: {}", describe(&e))))?;
            let is_ours = |o: &OutPoint, s: &Script| own.coins.contains(o) || own.scripts.contains_key(s);
            let ctx = OrderContext { network: self.network, policy_asset: policy, is_ours: &is_ours, now_ms: now };
            check_order(order, &ctx).map_err(reject)?
        };

        let reserved: HashSet<OutPoint> = self.reserved_outpoints().await?.into_iter().collect();
        let utxos = self.wollet.utxos().map_err(|e| svc(format!("lwk utxos failed: {}", describe(&e))))?;
        let mut coins: Vec<(OutPoint, u64)> = utxos
            .iter()
            .filter(|u| u.unblinded.asset == asset && !reserved.contains(&u.outpoint))
            .map(|u| (u.outpoint, u.unblinded.value))
            .collect();
        coins.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        if coins.is_empty() {
            return Err(reject(PayjoinRejectReason::InsufficientAsset));
        }

        // Derived from the wallet's own descriptor: the change is the
        // wallet's by construction.
        let own_change = self
            .wollet
            .change(None)
            .map_err(|e| svc(format!("lwk change address failed: {}", describe(&e))))?
            .address()
            .clone();
        let network = self.network;
        let fee_for = |inputs: usize| capped_asset_fee(network, &asset, &checked, estimated_network_fee(inputs));
        let external = external_utxo(&checked);
        let fee_rate = liquid_fee_rate::DEFAULT_SAT_PER_KVB as f32;
        // The first guess picks the coins by SideSwap's weights; each build
        // then measures the real fee.
        let (first, _) = pick_coins(&coins, request.drain, request.amount_sat, &fee_for).map_err(reject)?;
        let mut asset_fee = fee_for(first.len()).map_err(reject)?;
        let mut built = None;
        for _ in 0..MAX_BUILDS {
            let fee_now = asset_fee;
            let (picked, total) =
                pick_coins(&coins, request.drain, request.amount_sat, &|_| Ok(fee_now)).map_err(reject)?;
            let insufficient = || reject(PayjoinRejectReason::InsufficientAsset);
            let amount = if request.drain {
                total.checked_sub(asset_fee).filter(|a| *a > 0).ok_or_else(insufficient)?
            } else {
                request.amount_sat
            };
            let change = total.checked_sub(amount).and_then(|r| r.checked_sub(asset_fee)).ok_or_else(insufficient)?;
            let tx = self
                .wollet
                .tx_builder()
                .set_wallet_utxos(picked.clone())
                .add_external_utxos(vec![external.clone()])
                .and_then(|b| b.add_recipient(&address, amount, asset))
                .and_then(|b| b.add_recipient(&order.fee_address, asset_fee, asset))
                .and_then(|b| if change > 0 { b.add_recipient(&own_change, change, asset) } else { Ok(b) })
                .and_then(|b| b.drain_lbtc_to(&order.change_address))
                .and_then(|b| b.enable_ct_discount().fee_rate(Some(fee_rate)).build())
                .map_err(|e| svc(format!("lwk payjoin build failed: {}", describe(&e))))?;
            let network_fee = self.pset_fee(tx.pset()).map_err(|e| svc(describe(&e)))?;
            let required = capped_asset_fee(network, &asset, &checked, network_fee).map_err(reject)?;
            if required == asset_fee {
                built = Some((tx, picked, amount, change, network_fee));
                break;
            }
            asset_fee = required;
        }
        let (built, picked, amount, change, network_fee) =
            built.ok_or_else(|| svc("the PayJoin fee did not settle"))?;
        let pset = built.pset().clone();
        let expected =
            Expected { destination: &address, own_change: &own_change, asset, amount, asset_fee, change, network_fee };
        check_payjoin_pset(&pset, &picked, &checked, order, self.wollet.policy_asset(), &expected)?;
        self.remember_receiver(&built, &address);

        let mut reviewed = request.clone();
        reviewed.amount_sat = amount;
        let server_coin = OutPoint::new(checked.coin.txid, checked.coin.vout);
        let (_, server_value) = commitments(&checked.coin);
        let draft = LiquidDraft {
            pset: pset.to_string(),
            request: reviewed,
            address,
            asset_id: asset_text.clone(),
            amount_sat: amount,
            fee_sat: network_fee,
            payjoin: Some(PayjoinDraft {
                order_id: order.order_id.clone(),
                server_coin,
                server_script: checked.coin.script_pub_key.clone(),
                server_value,
            }),
        };
        let until = checked.expires_at_ms.saturating_sub(SIGN_MARGIN_MS);
        let (draft_id, expires_at_ms) = self.drafts.insert_until(now, draft, until);
        self.flush().await?;
        Ok(SendDraft {
            draft_id,
            chain: CHAIN,
            destination: request.destination.clone(),
            asset_id: Some(asset_text.clone()),
            amount_sat: amount,
            fee_sat: network_fee,
            drain: request.drain,
            inputs: picked.iter().map(super::outpoint_text).collect(),
            expires_at_ms,
            fee_asset_id: Some(asset_text),
            asset_fee_sat: Some(asset_fee),
        })
    }

    /// True when `draft_id` is a PayJoin draft that can still be confirmed.
    pub fn is_payjoin_draft(&self, draft_id: &str) -> bool {
        self.drafts.peek(draft_id, self.clock.now_ms()).is_some_and(|d| d.payjoin.is_some())
    }

    /// Takes the PayJoin draft `draft_id` for confirmation and gives what
    /// goes to SideSwap's `sign`. Refused with [`Error::DraftStale`] when
    /// the draft is unknown or expired or a coin it spends is no longer the
    /// wallet's to spend; a draft is taken once, whatever the outcome.
    pub async fn begin_payjoin(&mut self, draft_id: &str) -> Result<PendingPayjoin> {
        if self.drafts.peek(draft_id, self.clock.now_ms()).is_some_and(|d| d.payjoin.is_none()) {
            return Err(Error::InvalidState("not a PayJoin draft".into()));
        }
        let draft = self.drafts.take(draft_id, self.clock.now_ms())?;
        let payjoin = draft.payjoin.clone().ok_or_else(|| Error::InvalidState("not a PayJoin draft".into()))?;
        let pset = PartiallySignedTransaction::from_str(&draft.pset).map_err(svc)?;
        self.check_spendable(pset_inputs(&pset).into_iter().filter(|c| *c != payjoin.server_coin)).await?;
        Ok(PendingPayjoin { order_id: payjoin.order_id.clone(), sideswap_pset: for_sideswap(&pset).to_string(), draft })
    }

    /// Completes `pending` with `sideswap_signed`, SideSwap's answer, then
    /// signs, journals and broadcasts it as a send that pays for `purpose`.
    ///
    /// From SideSwap's PSET only the witness of SideSwap's coin is taken,
    /// once that PSET is the reviewed transaction and the witness a
    /// SIGHASH_ALL signature by the key of the coin; otherwise nothing is
    /// signed and [`Error::PayjoinRejected`] says why. The wallet signs its
    /// own coins, each one, and only them. The broadcast answers as
    /// [`Self::submit_journaled`] says.
    pub async fn finish_payjoin(
        &mut self,
        pending: PendingPayjoin,
        sideswap_signed: &str,
        mnemonic: &str,
        purpose: SendPurpose,
    ) -> Result<BroadcastResult> {
        if mnemonic.is_empty() {
            return Err(svc("mnemonic not available"));
        }
        let draft = pending.draft;
        let payjoin = draft.payjoin.clone().ok_or_else(|| Error::InvalidState("not a PayJoin draft".into()))?;
        let mut pset = PartiallySignedTransaction::from_str(&draft.pset).map_err(svc)?;
        let server_index = pset_inputs(&pset)
            .iter()
            .position(|c| *c == payjoin.server_coin)
            .ok_or_else(|| svc("the draft lost SideSwap's coin"))?;
        // Another spend may have taken a coin while SideSwap signed.
        self.check_spendable(pset_inputs(&pset).into_iter().filter(|c| *c != payjoin.server_coin)).await?;

        let theirs = PartiallySignedTransaction::from_str(sideswap_signed.trim())
            .map_err(|_| reject(PayjoinRejectReason::ServerPsetUnreadable))?;
        let ours_txid = txid_of(&pset).ok_or_else(|| svc("the draft does not extract"))?;
        if txid_of(&theirs) != Some(ours_txid) || theirs.inputs().len() != pset.inputs().len() {
            return Err(reject(PayjoinRejectReason::ServerPsetChanged));
        }
        let witness = theirs.inputs()[server_index]
            .final_script_witness
            .clone()
            .filter(|w| !w.is_empty())
            .ok_or(reject(PayjoinRejectReason::ServerSignatureMissing))?;
        let unsigned = pset.extract_tx().map_err(svc)?;
        check_server_witness(&unsigned, server_index, &payjoin, &witness).map_err(reject)?;
        pset.inputs_mut()[server_index].final_script_witness = Some(witness);

        let summary = OperationSummary {
            destination: draft.request.destination.clone(),
            asset_id: Some(draft.asset_id.clone()),
            amount_sat: draft.amount_sat,
            // The wallet pays no L-BTC: SideSwap's coin pays the network fee.
            fee_sat: 0,
        };
        let signed = self
            .journal_signed(LiquidSpend::Send(purpose), summary, |w| w.sign_wallet_inputs(pset, mnemonic, server_index))
            .await?;
        let txid = self.submit_journaled(signed).await?;
        Ok(self.record_outgoing(txid, &draft.request, &draft.asset_id, draft.amount_sat, 0))
    }

    /// Signs every input of `pset` but `server_index` with the wallet's
    /// keys, finalizes them as P2WPKH and extracts the transaction.
    fn sign_wallet_inputs(
        &self,
        mut pset: PartiallySignedTransaction,
        mnemonic: &str,
        server_index: usize,
    ) -> Result<Transaction> {
        let signer = liquid_signer(mnemonic, self.network).map_err(|e| svc(format!("lwk signPayjoin failed: {e}")))?;
        let added = signer.sign(&mut pset).map_err(|e| svc(format!("lwk signPayjoin failed: {e}")))?;
        let wallet_inputs = pset.inputs().len() - 1;
        if added as usize != wallet_inputs || !pset.inputs()[server_index].partial_sigs.is_empty() {
            return Err(reject(PayjoinRejectReason::WalletSignatureMissing));
        }
        for (i, input) in pset.inputs_mut().iter_mut().enumerate() {
            if i == server_index {
                continue;
            }
            let (pk, sig) =
                input.partial_sigs.iter().next().ok_or(reject(PayjoinRejectReason::WalletSignatureMissing))?;
            input.final_script_witness = Some(vec![sig.clone(), pk.to_bytes()]);
        }
        pset.extract_tx().map_err(|e| svc(format!("lwk signPayjoin failed: {e}")))
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use lwk_wollet::elements::bitcoin::PublicKey as WalletKey;
    use lwk_wollet::elements::confidential::{AssetBlindingFactor, ValueBlindingFactor};
    use lwk_wollet::elements::secp256k1_zkp::rand::thread_rng;
    use lwk_wollet::elements::secp256k1_zkp::{Secp256k1, SecretKey};
    use lwk_wollet::elements::{AddressParams, LockTime, TxIn};

    use super::super::paid_to;
    use super::super::swap_sign::tests::{fund, lbtc, wallet, Utxo, Wallet, ABANDON};
    use super::*;
    use crate::sideswap::payjoin::OrderContext as Ctx;
    use crate::sideswap::payjoin::{asset_fee, ServerUtxo, TESTNET_USDT_ASSET_ID};
    use crate::testing::block_on;

    const ONE: u64 = 100_000_000;
    /// The test wallet's clock.
    const NOW: u64 = 1_000;

    fn usdt() -> AssetId {
        AssetId::from_str(TESTNET_USDT_ASSET_ID).unwrap()
    }

    fn testnet_address() -> Address {
        let secp = Secp256k1::new();
        let key = WalletKey::new(SecretKey::new(&mut thread_rng()).public_key(&secp));
        let blinding = SecretKey::new(&mut thread_rng()).public_key(&secp);
        Address::p2wpkh(&key, Some(blinding), &AddressParams::LIQUID_TESTNET)
    }

    /// SideSwap's key and an L-BTC coin of `value` on its P2WPKH address.
    struct Server {
        key: SecretKey,
        coin: ServerUtxo,
    }

    fn server(w: &Wallet, value: u64) -> Server {
        let secp = Secp256k1::new();
        let key = SecretKey::new(&mut thread_rng());
        let blinding = SecretKey::new(&mut thread_rng()).public_key(&secp);
        let address =
            Address::p2wpkh(&WalletKey::new(key.public_key(&secp)), Some(blinding), &AddressParams::LIQUID_TESTNET);
        let asset = lbtc(w);
        let unblinded = TxOutSecrets::new(asset, AssetBlindingFactor::zero(), value, ValueBlindingFactor::zero());
        let (txout, abf, vbf, _) =
            TxOut::new_not_last_confidential(&mut thread_rng(), &secp, value, address, asset, &[unblinded]).unwrap();
        let tx = Transaction {
            version: 2,
            lock_time: LockTime::ZERO,
            input: vec![TxIn::default()],
            output: vec![txout.clone()],
        };
        Server {
            key,
            coin: coin_of(&Utxo {
                outpoint: OutPoint::new(tx.txid(), 0),
                txout,
                secrets: TxOutSecrets::new(asset, abf, value, vbf),
            }),
        }
    }

    /// `utxo` as an order lists a coin.
    fn coin_of(utxo: &Utxo) -> ServerUtxo {
        ServerUtxo {
            txid: utxo.outpoint.txid,
            vout: utxo.outpoint.vout,
            script_pub_key: utxo.txout.script_pubkey.clone(),
            asset_id: utxo.secrets.asset,
            value: utxo.secrets.value,
            asset_bf: utxo.secrets.asset_bf,
            value_bf: utxo.secrets.value_bf,
            asset_commitment: utxo.txout.asset.commitment().unwrap(),
            value_commitment: utxo.txout.value.commitment().unwrap(),
        }
    }

    fn order(coins: Vec<ServerUtxo>) -> StartResponse {
        StartResponse {
            order_id: "LAjQoEHG0vlGoHIXUXnH".into(),
            expires_at: NOW + 120_000,
            price: 98_367.0,
            fixed_fee: 4_000_000,
            fee_address: testnet_address(),
            change_address: testnet_address(),
            utxos: coins,
        }
    }

    /// A testnet wallet with 50 USDt and 50 000 sats of L-BTC, and SideSwap
    /// with a coin of 100 000 sats.
    struct Setup {
        w: Wallet,
        usdt_coin: Utxo,
        lbtc_coin: Utxo,
        server: Server,
        order: StartResponse,
        to: Address,
    }

    fn setup() -> Setup {
        let mut w = wallet();
        let usdt_coin = fund(&mut w, 0, usdt(), 50 * ONE);
        let policy = lbtc(&w);
        let lbtc_coin = fund(&mut w, 1, policy, 50_000);
        let server = server(&w, 100_000);
        let order = order(vec![server.coin.clone()]);
        Setup { w, usdt_coin, lbtc_coin, server, order, to: testnet_address() }
    }

    fn request(to: &Address, amount: u64) -> SendRequest {
        let mut r = SendRequest::new(CHAIN, to.to_string(), amount);
        r.asset_id = Some(TESTNET_USDT_ASSET_ID.into());
        r
    }

    fn prepare(s: &mut Setup, r: &SendRequest) -> Result<SendDraft> {
        block_on(s.w.prepare_payjoin_draft(r, &s.order))
    }

    fn rejected(reason: PayjoinRejectReason) -> Error {
        Error::PayjoinRejected { reason }
    }

    fn input_of(p: &PartiallySignedTransaction, coin: OutPoint) -> usize {
        pset_inputs(p).iter().position(|c| *c == coin).unwrap()
    }

    /// What SideSwap answers: the PSET it got, with its coin signed by `key`.
    fn signed_by(key: &SecretKey, coin: &ServerUtxo, pending: &PendingPayjoin) -> String {
        let mut p = PartiallySignedTransaction::from_str(pending.sideswap_pset()).unwrap();
        let index = input_of(&p, OutPoint::new(coin.txid, coin.vout));
        let tx = p.extract_tx().unwrap();
        let pk = WalletKey::new(key.public_key(SECP256K1)).to_bytes();
        let script_code = Script::new_p2pkh(&PubkeyHash::hash(&pk));
        let (_, value) = commitments(coin);
        let sighash = SighashCache::new(&tx).segwitv0_sighash(index, &script_code, value, EcdsaSighashType::All);
        let mut sig =
            SECP256K1.sign_ecdsa(&Message::from_digest(sighash.to_byte_array()), key).serialize_der().to_vec();
        sig.push(EcdsaSighashType::All.as_u32() as u8);
        p.inputs_mut()[index].final_script_witness = Some(vec![sig, pk]);
        p.to_string()
    }

    /// The bridge runs these futures on a thread pool: they must be `Send`.
    #[allow(dead_code)]
    fn the_payjoin_futures_are_send(mut s: Setup, r: SendRequest, p: PendingPayjoin) {
        fn send<T: Send>(_: T) {}
        send(s.w.prepare_payjoin_draft(&r, &s.order));
        send(s.w.begin_payjoin("id"));
        send(s.w.finish_payjoin(p, "", ABANDON, SendPurpose::Payment));
    }

    #[test]
    fn sideswap_weights_estimate_the_fee_and_coins_are_picked_largest_first() {
        // 222 + 2 × 275 + 4 × 266 = 1 836 WU, 459 vB at 0.1 sat/vB.
        assert_eq!(estimated_network_fee(1), 46);
        assert!(estimated_network_fee(3) > estimated_network_fee(1));
        let coin = |v: u8| (OutPoint::new(lwk_wollet::elements::Txid::all_zeros(), u32::from(v)), u64::from(v) * 10);
        let coins = [coin(9), coin(5), coin(1)];
        let fee = |n: usize| Ok(n as u64);
        assert_eq!(pick_coins(&coins, false, 80, &fee), Ok((vec![coins[0].0], 90)));
        assert_eq!(pick_coins(&coins, false, 90, &fee), Ok((vec![coins[0].0, coins[1].0], 140)));
        assert_eq!(pick_coins(&coins, false, 150, &fee), Err(PayjoinRejectReason::InsufficientAsset));
        assert_eq!(pick_coins(&coins, true, 0, &fee).unwrap().1, 150, "a drain takes every coin");
    }

    #[test]
    fn a_payjoin_pays_sideswap_in_the_asset_and_spends_no_l_btc_of_the_wallet() {
        let mut s = setup();
        let r = request(&s.to, 10 * ONE);
        let draft = prepare(&mut s, &r).unwrap();

        assert_eq!(draft.amount_sat, 10 * ONE);
        assert_eq!(draft.fee_asset_id.as_deref(), Some(TESTNET_USDT_ASSET_ID));
        let fee = draft.asset_fee_sat.unwrap();
        assert_eq!(Some(fee), asset_fee(draft.fee_sat, 98_367.0, 4_000_000), "exactly SideSwap's fee");
        assert!(draft.fee_sat > 0 && fee < ONE, "{draft:?}");
        assert_eq!(
            draft.inputs,
            [super::super::outpoint_text(&s.usdt_coin.outpoint)],
            "no L-BTC coin, no coin of SideSwap"
        );
        assert_eq!(draft.expires_at_ms, s.order.expires_at - SIGN_MARGIN_MS);

        let pending = block_on(s.w.begin_payjoin(&draft.draft_id)).unwrap();
        assert_eq!(pending.order_id(), "LAjQoEHG0vlGoHIXUXnH");
        let p = PartiallySignedTransaction::from_str(pending.sideswap_pset()).unwrap();
        assert!(!pset_inputs(&p).contains(&s.lbtc_coin.outpoint));
        assert_eq!(p.inputs().len(), 2);
        let usdt_text = TESTNET_USDT_ASSET_ID;
        assert_eq!(paid_to(&p, &s.to, usdt_text).unwrap(), 10 * ONE);
        assert_eq!(paid_to(&p, &s.order.fee_address, usdt_text).unwrap(), fee);
        assert_eq!(paid_to(&p, &s.order.change_address, &lbtc(&s.w).to_string()).unwrap(), 100_000 - draft.fee_sat);
        // SideSwap learns neither the values nor the key paths of the wallet.
        for input in p.inputs() {
            assert!(input.amount.is_none() && input.asset.is_none(), "{input:?}");
            assert!(input.blind_value_proof.is_none() && input.blind_asset_proof.is_none());
            assert!(input.bip32_derivation.is_empty());
            assert!(input.witness_utxo.is_some(), "SideSwap signs over its commitments");
        }
        assert!(p.outputs().iter().all(|o| o.bip32_derivation.is_empty()) && p.global.xpub.is_empty());
    }

    #[test]
    fn a_drain_sends_the_balance_minus_the_fee_without_asset_change() {
        let mut s = setup();
        let mut r = request(&s.to, 0);
        r.drain = true;
        let draft = prepare(&mut s, &r).unwrap();
        let fee = draft.asset_fee_sat.unwrap();
        assert_eq!(draft.amount_sat, 50 * ONE - fee);
        let pending = block_on(s.w.begin_payjoin(&draft.draft_id)).unwrap();
        let p = PartiallySignedTransaction::from_str(pending.sideswap_pset()).unwrap();
        // The destination, SideSwap's fee, its L-BTC change and the fee.
        assert_eq!(p.outputs().len(), 4);
    }

    #[test]
    fn what_the_asset_cannot_cover_with_its_fee_is_refused() {
        let mut s = setup();
        let all = request(&s.to, 50 * ONE);
        assert_eq!(prepare(&mut s, &all), Err(rejected(PayjoinRejectReason::InsufficientAsset)));
        let mut lbtc_send = request(&s.to, 1_000);
        lbtc_send.asset_id = Some(lbtc(&s.w).to_string());
        assert_eq!(prepare(&mut s, &lbtc_send), Err(rejected(PayjoinRejectReason::AssetNotOffered)));
        let mut pricey = s.order.clone();
        pricey.price = 1e9;
        let r = request(&s.to, ONE);
        let e = block_on(s.w.prepare_payjoin_draft(&r, &pricey)).unwrap_err();
        assert!(matches!(e, Error::PayjoinRejected { reason: PayjoinRejectReason::FeeAboveCap { .. } }), "{e:?}");
    }

    #[test]
    fn an_order_that_offers_a_coin_of_the_wallet_is_refused() {
        let mut s = setup();
        let r = request(&s.to, ONE);
        let whole = coin_of(&s.lbtc_coin);
        // Told by its outpoint alone, and by its script alone.
        let mut renamed = whole.clone();
        renamed.script_pub_key = s.server.coin.script_pub_key.clone();
        let mut elsewhere = whole.clone();
        elsewhere.vout += 1;
        for coin in [whole, renamed, elsewhere] {
            s.order = order(vec![coin]);
            assert_eq!(prepare(&mut s, &r), Err(rejected(PayjoinRejectReason::ServerCoinIsOurs)));
        }
        let mut s = setup();
        let r = request(&s.to, ONE);
        s.order.expires_at = NOW + 1_000;
        assert_eq!(prepare(&mut s, &r), Err(rejected(PayjoinRejectReason::OrderExpired)));
    }

    #[test]
    fn the_check_refuses_any_output_or_input_the_wallet_did_not_name() {
        let mut s = setup();
        let own_change = s.w.wollet.change(None).unwrap().address().clone();
        let r = request(&s.to, 10 * ONE);
        let draft = prepare(&mut s, &r).unwrap();
        let pending = block_on(s.w.begin_payjoin(&draft.draft_id)).unwrap();
        let built = PartiallySignedTransaction::from_str(pending.sideswap_pset()).unwrap();
        let not_ours = |_: &OutPoint, _: &Script| false;
        let ctx = Ctx { network: s.w.network, policy_asset: lbtc(&s.w), is_ours: &not_ours, now_ms: NOW };
        let checked = check_order(&s.order, &ctx).unwrap();
        let fee = draft.asset_fee_sat.unwrap();
        let expected = Expected {
            destination: &s.to,
            own_change: &own_change,
            asset: usdt(),
            amount: 10 * ONE,
            asset_fee: fee,
            change: 40 * ONE - fee,
            network_fee: draft.fee_sat,
        };
        let picked = [s.usdt_coin.outpoint];
        let check =
            |p: &PartiallySignedTransaction| check_payjoin_pset(p, &picked, &checked, &s.order, lbtc(&s.w), &expected);
        assert_eq!(check(&built), Ok(()));

        let unexpected = Err(rejected(PayjoinRejectReason::UnexpectedBalanceChange));
        let mut more = built.clone();
        more.add_output(lwk_wollet::elements::pset::Output::new_explicit(
            testnet_address().script_pubkey(),
            1,
            usdt(),
            None,
        ));
        assert_eq!(check(&more), unexpected, "an output the wallet did not name");
        for i in 0..built.outputs().len() {
            let mut bumped = built.clone();
            bumped.outputs_mut()[i].amount = bumped.outputs()[i].amount.map(|a| a + 1);
            assert_eq!(check(&bumped), unexpected, "output {i} pays another amount");
            let mut moved = built.clone();
            moved.outputs_mut()[i].script_pubkey = testnet_address().script_pubkey();
            assert_eq!(check(&moved), unexpected, "output {i} goes elsewhere");
        }
        let mut lbtc_in = built.clone();
        lbtc_in.add_input(lwk_wollet::elements::pset::Input::from_prevout(s.lbtc_coin.outpoint));
        assert_eq!(check(&lbtc_in), unexpected, "a coin of L-BTC of the wallet");
    }

    #[test]
    fn a_payjoin_draft_confirms_only_through_sideswap() {
        let mut s = setup();
        let r = request(&s.to, ONE);
        let draft = prepare(&mut s, &r).unwrap();
        assert!(s.w.is_payjoin_draft(&draft.draft_id));
        let e = block_on(s.w.send_draft(&draft.draft_id, ABANDON, SendPurpose::Payment)).unwrap_err();
        assert!(matches!(e, Error::InvalidState(_)), "{e:?}");
        assert!(!s.w.is_payjoin_draft("unknown"));
        assert!(matches!(block_on(s.w.begin_payjoin("unknown")), Err(Error::DraftStale { .. })));
    }

    /// A fresh PayJoin of 1 USDt taken for confirmation.
    fn pending(s: &mut Setup) -> PendingPayjoin {
        let r = request(&s.to, ONE);
        let draft = prepare(s, &r).unwrap();
        block_on(s.w.begin_payjoin(&draft.draft_id)).unwrap()
    }

    fn finish(s: &mut Setup, pending: PendingPayjoin, answer: &str) -> Result<BroadcastResult> {
        block_on(s.w.finish_payjoin(pending, answer, ABANDON, SendPurpose::Payment))
    }

    #[test]
    fn sideswap_answers_that_sign_nothing_reviewed_are_refused_before_anything_is_journaled() {
        let mut s = setup();
        let coin = s.server.coin.clone();

        let p = pending(&mut s);
        assert_eq!(finish(&mut s, p, "not a pset"), Err(rejected(PayjoinRejectReason::ServerPsetUnreadable)));

        // Another output: SideSwap signed another transaction.
        let p = pending(&mut s);
        let mut changed = PartiallySignedTransaction::from_str(&signed_by(&s.server.key, &coin, &p)).unwrap();
        changed.outputs_mut()[0].script_pubkey = testnet_address().script_pubkey();
        assert_eq!(finish(&mut s, p, &changed.to_string()), Err(rejected(PayjoinRejectReason::ServerPsetChanged)));

        let p = pending(&mut s);
        let bare = p.sideswap_pset().to_owned();
        assert_eq!(finish(&mut s, p, &bare), Err(rejected(PayjoinRejectReason::ServerSignatureMissing)));

        let p = pending(&mut s);
        let stranger = signed_by(&SecretKey::new(&mut thread_rng()), &coin, &p);
        assert_eq!(finish(&mut s, p, &stranger), Err(rejected(PayjoinRejectReason::ServerSignatureInvalid)));

        assert!(block_on(s.w.ops().list()).unwrap().is_empty(), "nothing journaled, nothing reserved");
        assert!(block_on(s.w.reserved_outpoints()).unwrap().is_empty());
    }

    #[cfg(feature = "electrum")]
    #[test]
    fn a_signed_payjoin_is_journaled_and_broadcast_with_both_parties_signatures() {
        use crate::store::operations::OperationKind;
        use crate::testing::net::{Broadcast, FakeElectrum};
        use crate::wallet::backend::ChainBackend;

        let mut s = setup();
        let electrum = FakeElectrum::liquid();
        s.w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
        electrum.set_broadcast(Broadcast::Accept);
        let p = pending(&mut s);
        let answer = signed_by(&s.server.key, &s.server.coin, &p);

        let result = block_on(s.w.finish_payjoin(p, &answer, ABANDON, SendPurpose::PixWithdrawal)).unwrap();

        let tx: Transaction = lwk_wollet::elements::encode::deserialize(&electrum.broadcasts()[0]).unwrap();
        assert_eq!(tx.txid().to_string(), result.tx_id);
        assert_eq!(tx.input.len(), 2);
        assert!(tx.input.iter().all(|i| i.witness.script_witness.len() == 2), "both coins signed");
        assert_eq!(result.fee_paid_sat, Some(0), "the wallet pays no L-BTC");
        let ops = block_on(s.w.ops().list()).unwrap();
        assert_eq!(ops.len(), 1);
        assert_eq!((ops[0].kind, ops[0].purpose), (OperationKind::LiquidSend, Some(SendPurpose::PixWithdrawal)));
        assert!(!block_on(s.w.reserved_outpoints()).unwrap().contains(&s.lbtc_coin.outpoint));
        // The explorer link shows the payment only: neither the asset change
        // nor what SideSwap got.
        let revealed = block_on(s.w.unblinding(&result.tx_id)).unwrap().unwrap();
        assert!(revealed.starts_with(&format!("{ONE},{TESTNET_USDT_ASSET_ID},")), "{revealed}");
        assert_eq!(revealed.split(',').count(), 4);
    }
}
