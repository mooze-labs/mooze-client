//! What lets a block explorer show the amounts of a Liquid transaction.
//!
//! Liquid hides the amount and the asset of each output. An explorer shows
//! them when its link carries them after `#blinded=`, with the blinding
//! factors that prove them. Whoever has such a link sees the amounts, so the
//! host makes one only when the user asks.
//!
//! - A transaction received reveals the outputs that pay the wallet.
//! - A send reveals the output of its recipient, never the change, which
//!   would tell what the wallet holds. The factors of the recipient exist
//!   only while the transaction is built: [`ReceiverBook`] holds those of
//!   the last builds, and the journal takes them when one is signed. A send
//!   the journal does not know, older or of another device, reveals nothing.
//!
//! Every factor is checked against the transaction before it is given.

use std::collections::VecDeque;
use std::str::FromStr;

use lwk_wollet::elements::bitcoin::bip32::ChildNumber;
use lwk_wollet::elements::confidential::{Asset, AssetBlindingFactor, Value, ValueBlindingFactor};
use lwk_wollet::elements::secp256k1_zkp::SECP256K1;
use lwk_wollet::elements::{Address, AssetId, TxOut, TxOutSecrets, Txid};
use lwk_wollet::{BuiltTx, TxOutDetails};

use super::{describe, svc, LiquidWallet};
use crate::ports::{Clock, KvStore};
use crate::store::operations::BlindedOutput;
use crate::{Error, Result};

/// Builds whose recipient is kept. The send form builds at each edit, and
/// only the last ones can still be signed.
const KEPT_BUILDS: usize = 16;

/// The recipients of the last transactions built, by txid. A signature does
/// not change the txid of the wallet's segwit inputs.
#[derive(Debug, Default)]
pub(super) struct ReceiverBook(VecDeque<(Txid, BlindedOutput)>);

impl ReceiverBook {
    fn keep(&mut self, txid: Txid, output: BlindedOutput) {
        if self.0.len() == KEPT_BUILDS {
            self.0.pop_front();
        }
        self.0.push_back((txid, output));
    }

    pub(super) fn of(&self, txid: &Txid) -> Option<&BlindedOutput> {
        self.0.iter().find(|(id, _)| id == txid).map(|(_, output)| output)
    }
}

fn blinded_output(vout: u32, secrets: &TxOutSecrets) -> BlindedOutput {
    BlindedOutput {
        vout,
        amount_sat: secrets.value,
        asset_id: secrets.asset.to_string(),
        amount_blinder: secrets.value_bf.to_string(),
        asset_blinder: secrets.asset_bf.to_string(),
    }
}

/// Whether `output` pays an address the wallet gives out, not its change.
fn is_received(output: &TxOutDetails) -> bool {
    output.path().is_some_and(|path| path[0] == ChildNumber::Normal { index: 0 })
}

/// Whether `claimed` is what `output` commits to. False for an output that
/// hides nothing: there is nothing to reveal.
fn opens(output: &TxOut, claimed: &BlindedOutput) -> bool {
    let (Ok(asset), Ok(asset_bf), Ok(value_bf)) = (
        AssetId::from_str(&claimed.asset_id),
        AssetBlindingFactor::from_str(&claimed.asset_blinder),
        ValueBlindingFactor::from_str(&claimed.amount_blinder),
    ) else {
        return false;
    };
    output.asset == Asset::new_confidential(SECP256K1, asset, asset_bf)
        && output.value
            == Value::new_confidential_from_assetid(SECP256K1, claimed.amount_sat, asset, value_bf, asset_bf)
}

impl<K: KvStore + Clone, C: Clock> LiquidWallet<K, C> {
    /// Holds what opens the output of `built` that pays `address`. Nothing
    /// when that output is not blinded, or when it cannot be told apart
    /// from another one to the same address.
    pub(super) fn remember_receiver(&mut self, built: &BuiltTx, address: &Address) {
        // Never applied to the wallet: only read, as LWK shares the
        // blinding factors of a build no other way.
        let Ok(update) = built.update(&self.wollet) else { return };
        let script = address.script_pubkey();
        let paid: Vec<usize> =
            (0..).zip(built.pset().outputs()).filter(|(_, o)| o.script_pubkey == script).map(|(i, _)| i).collect();
        let [vout] = paid[..] else { return };
        if let Some((outpoint, secrets)) = update.new_txs.unblinds.iter().find(|(o, _)| o.vout as usize == vout) {
            self.receivers.keep(outpoint.txid, blinded_output(outpoint.vout, secrets));
        }
    }

    /// The text that goes after `#blinded=` in the explorer link of `txid`:
    /// `amount,asset,amount blinder,asset blinder` for each output it
    /// reveals. `None` when there is nothing to reveal: see the module
    /// documentation.
    pub async fn unblinding(&self, txid: &str) -> Result<Option<String>> {
        let id = Txid::from_str(txid.trim()).map_err(|e| Error::invalid(format!("invalid txid: {e}")))?;
        let name = id.to_string();
        let journaled = self.ops().list().await?.into_iter().find(|op| op.txid.as_deref() == Some(name.as_str()));
        let found = self.wollet.transaction(&id);
        let found = found.map_err(|e| svc(format!("lwk transaction failed: {}", describe(&e))))?;
        let Some((details, tx)) = found.as_ref().and_then(|d| Some((d, d.tx()?))) else {
            return Ok(None);
        };
        let outputs: Vec<BlindedOutput> = match journaled {
            Some(op) => op.receiver.into_iter().collect(),
            // A coin of the wallet went in: some output may be the change.
            None if details.inputs().iter().any(TxOutDetails::is_mine) => Vec::new(),
            None => details
                .outputs()
                .iter()
                .filter(|o| is_received(o))
                .filter_map(|o| Some(blinded_output(o.outpoint().vout, &o.unblinded()?)))
                .collect(),
        };
        let proven: Vec<String> = outputs
            .iter()
            .filter(|o| tx.output.get(o.vout as usize).is_some_and(|on_chain| opens(on_chain, o)))
            .map(|o| format!("{},{},{},{}", o.amount_sat, o.asset_id, o.amount_blinder, o.asset_blinder))
            .collect();
        Ok((!proven.is_empty()).then(|| proven.join(",")))
    }
}

#[cfg(all(test, feature = "electrum", not(target_arch = "wasm32")))]
mod tests {
    use lwk_wollet::elements::Transaction;
    use lwk_wollet::Chain;

    use super::super::swap_sign::tests::{dealer_address, fund, fund_address, lbtc, wallet, Wallet, ABANDON};
    use super::super::CHAIN;
    use super::*;
    use crate::domain::SendRequest;
    use crate::store::operations::OPERATIONS_PREFIX;
    use crate::testing::block_on;
    use crate::testing::net::FakeElectrum;
    use crate::wallet::backend::ChainBackend;

    struct Setup {
        w: Wallet,
        electrum: FakeElectrum,
    }

    /// A testnet wallet that received 50 000 sats of L-BTC.
    fn setup() -> (Setup, String) {
        let mut w = wallet();
        let policy = lbtc(&w);
        let deposit = fund(&mut w, 0, policy, 50_000).outpoint.txid.to_string();
        let electrum = FakeElectrum::liquid();
        w.set_backend(ChainBackend::Electrum(electrum.config()), electrum.resolver()).unwrap();
        (Setup { w, electrum }, deposit)
    }

    fn send(s: &mut Setup, to: &Address, drain: bool) -> (String, Transaction) {
        let mut request = SendRequest::new(CHAIN, to.to_string(), if drain { 0 } else { 10_000 });
        request.fee_rate_override_sat_per_vbyte = Some(0.1);
        request.drain = drain;
        let txid = block_on(s.w.send_onchain(&request, ABANDON)).unwrap().tx_id;
        let raw = s.electrum.broadcasts().pop().unwrap();
        (txid, lwk_wollet::elements::encode::deserialize(&raw).unwrap())
    }

    /// The outputs of `tx` that `text` opens, as an explorer finds them: by
    /// their commitments, with the amount each one shows.
    fn shown(tx: &Transaction, text: &str) -> Vec<(usize, u64)> {
        let fields: Vec<&str> = text.split(',').collect();
        assert_eq!(fields.len() % 4, 0, "{text}");
        let mut shown = Vec::new();
        for f in fields.chunks(4) {
            let claimed = BlindedOutput {
                vout: 0,
                amount_sat: f[0].parse().unwrap(),
                asset_id: f[1].into(),
                amount_blinder: f[2].into(),
                asset_blinder: f[3].into(),
            };
            let vout = tx.output.iter().position(|o| opens(o, &claimed)).expect("it opens no output");
            shown.push((vout, claimed.amount_sat));
        }
        shown
    }

    fn output_to(tx: &Transaction, to: &Address) -> usize {
        tx.output.iter().position(|o| o.script_pubkey == to.script_pubkey()).unwrap()
    }

    #[test]
    fn a_send_reveals_its_recipient_and_never_the_change() {
        let (mut s, _) = setup();
        let to = dealer_address();
        let (txid, tx) = send(&mut s, &to, false);
        assert_eq!(tx.output.iter().filter(|o| o.value.is_confidential()).count(), 2, "the recipient and the change");

        let text = block_on(s.w.unblinding(&txid)).unwrap().unwrap();

        assert_eq!(shown(&tx, &text), [(output_to(&tx, &to), 10_000)]);
    }

    #[test]
    fn the_factors_kept_are_of_the_transaction_signed_not_of_the_last_build() {
        let (mut s, _) = setup();
        let to = dealer_address();
        let request = SendRequest::new(CHAIN, to.to_string(), 10_000);
        let draft = block_on(s.w.prepare_draft(&request)).unwrap();
        let other = SendRequest::new(CHAIN, dealer_address().to_string(), 20_000);
        block_on(s.w.build_send(&other)).unwrap();

        let purpose = crate::store::operations::SendPurpose::Payment;
        let txid = block_on(s.w.send_draft(&draft.draft_id, ABANDON, purpose)).unwrap().tx_id;

        let tx = lwk_wollet::elements::encode::deserialize(&s.electrum.broadcasts()[0]).unwrap();
        let text = block_on(s.w.unblinding(&txid)).unwrap().unwrap();
        assert_eq!(shown(&tx, &text), [(output_to(&tx, &to), 10_000)]);
    }

    #[test]
    fn a_drain_and_a_peg_out_reveal_what_they_paid() {
        let (mut s, _) = setup();
        let to = dealer_address();
        let (txid, tx) = send(&mut s, &to, true);
        let text = block_on(s.w.unblinding(&txid)).unwrap().unwrap();
        let paid = shown(&tx, &text);
        assert_eq!((paid.len(), paid[0].0), (1, output_to(&tx, &to)));
        assert!((49_000..50_000).contains(&paid[0].1), "{paid:?}");

        let (mut s, _) = setup();
        let draft = block_on(s.w.build_lbtc_send(&to.to_string(), 30_000, Some(0.1), false)).unwrap();
        let signed = block_on(s.w.sign_peg_funding(&draft, ABANDON, "order")).unwrap();
        let txid = block_on(s.w.submit_journaled(signed)).unwrap();
        let tx = lwk_wollet::elements::encode::deserialize(&s.electrum.broadcasts()[0]).unwrap();
        let text = block_on(s.w.unblinding(&txid)).unwrap().unwrap();
        assert_eq!(shown(&tx, &text), [(output_to(&tx, &to), 30_000)]);
    }

    #[test]
    fn a_transaction_received_reveals_what_the_wallet_got() {
        let (s, deposit) = setup();
        let tx = s.w.wollet.transaction(&deposit.parse().unwrap()).unwrap().unwrap().tx().unwrap().clone();
        let text = block_on(s.w.unblinding(&deposit)).unwrap().unwrap();
        assert_eq!(shown(&tx, &text), [(0, 50_000)]);
        assert_eq!(block_on(s.w.unblinding(&deposit.to_uppercase())).unwrap(), Some(text));
    }

    #[test]
    fn a_send_the_journal_does_not_know_reveals_nothing() {
        let own = wallet().wollet.address(Some(3)).unwrap().address().clone();
        for to in [dealer_address(), own] {
            let (mut s, _) = setup();
            let (txid, _) = send(&mut s, &to, false);
            // As after a reinstall, or for a send of an older version.
            for key in block_on(s.w.kv.list_keys(OPERATIONS_PREFIX)).unwrap() {
                block_on(s.w.kv.delete(&key)).unwrap();
            }
            let change = s.w.wollet.txos().unwrap().into_iter().filter(|o| o.ext_int == Chain::Internal);
            assert_eq!(change.count(), 1, "the wallet knows its change");
            assert_eq!(block_on(s.w.unblinding(&txid)).unwrap(), None);
        }
    }

    #[test]
    fn what_a_change_address_receives_is_not_revealed() {
        let (mut s, _) = setup();
        let change = s.w.wollet.change(Some(0)).unwrap().address().clone();
        let policy = lbtc(&s.w);
        let txid = fund_address(&mut s.w, &change, policy, 7_000).outpoint.txid.to_string();
        assert_eq!(block_on(s.w.unblinding(&txid)).unwrap(), None);
    }

    #[test]
    fn factors_that_do_not_open_the_output_are_never_given() {
        let (mut s, _) = setup();
        let (txid, _) = send(&mut s, &dealer_address(), false);
        let op = block_on(s.w.ops().list()).unwrap().remove(0);
        let kept = op.receiver.unwrap();
        for wrong in [
            BlindedOutput { amount_sat: 10_001, ..kept.clone() },
            BlindedOutput { amount_blinder: kept.asset_blinder.clone(), ..kept.clone() },
            BlindedOutput { asset_id: "not hex".into(), ..kept.clone() },
            BlindedOutput { vout: 9, ..kept.clone() },
        ] {
            block_on(s.w.ops().record_receiver(&op.local_id, wrong)).unwrap();
            assert_eq!(block_on(s.w.unblinding(&txid)).unwrap(), None);
        }
        block_on(s.w.ops().record_receiver(&op.local_id, kept)).unwrap();
        assert!(block_on(s.w.unblinding(&txid)).unwrap().is_some());
    }

    #[test]
    fn a_transaction_of_nobody_reveals_nothing() {
        let (s, _) = setup();
        assert_eq!(block_on(s.w.unblinding(&"ab".repeat(32))).unwrap(), None);
        assert!(matches!(block_on(s.w.unblinding("x")), Err(Error::InvalidInput(_))));
    }
}
