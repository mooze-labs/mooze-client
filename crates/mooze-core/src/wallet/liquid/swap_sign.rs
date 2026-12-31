//! Signing of a SideSwap PSET, only once it matches the accepted quote.

use std::collections::BTreeMap;
use std::str::FromStr;

use lwk_common::Signer;
use lwk_wollet::elements::pset::PartiallySignedTransaction;
use lwk_wollet::elements::OutPoint;

use super::{outpoint_text, svc, LiquidWallet};
use crate::ports::{Clock, KvStore};
use crate::sideswap::verify::{AcceptedQuote, OwnedInput, SwapRejectReason};
use crate::store::operations::{OperationKind, OperationSummary};
use crate::wallet::descriptors::liquid_signer;
use crate::{Error, Result};

fn reject(reason: SwapRejectReason) -> Error {
    Error::SwapPsetRejected { reason }
}

impl<K: KvStore + Clone, C: Clock> LiquidWallet<K, C> {
    /// Signs `pset`, the PSET SideSwap sent for `quote`, once it checks out.
    ///
    /// The wallet inputs must be the UTXOs the quote offered, each asking
    /// for SIGHASH_ALL, and the change of the wallet balance must be what the
    /// quote promised (`sideswap::verify`). Only then does the signer run,
    /// and it must sign every wallet input. Otherwise nothing is signed and
    /// [`Error::SwapPsetRejected`] says why.
    pub fn sign_swap_pset(&self, pset: &str, mnemonic: &str, quote: &AcceptedQuote) -> Result<String> {
        let mut p =
            PartiallySignedTransaction::from_str(pset.trim()).map_err(|_| reject(SwapRejectReason::Unreadable))?;
        let mut owned = Vec::new();
        for input in p.inputs_mut().iter_mut() {
            let outpoint = OutPoint { txid: input.previous_txid, vout: input.previous_output_index };
            if let Some(mut txout) = self.wallet_txout(&outpoint) {
                input.in_utxo_rangeproof = txout.witness.rangeproof.take();
                input.witness_utxo = Some(txout);
                owned.push(OwnedInput {
                    outpoint: (outpoint.txid.to_string(), outpoint.vout),
                    sighash: input.sighash_type.map(|s| s.to_u32()),
                });
            }
        }
        quote.check_inputs(&owned).map_err(reject)?;

        self.wollet.add_details(&mut p).map_err(|_| reject(SwapRejectReason::Unreadable))?;
        let details = self.wollet.get_details(&p).map_err(|_| reject(SwapRejectReason::Unreadable))?;
        let net: BTreeMap<String, i64> =
            details.balance().balances().iter().map(|(asset, change)| (asset.to_string(), *change)).collect();
        quote.check_net(&net, self.policy_asset()).map_err(reject)?;

        let signer = liquid_signer(mnemonic, self.network).map_err(|e| svc(format!("lwk signSwapPset failed: {e}")))?;
        let added = signer.sign(&mut p).map_err(|e| svc(format!("lwk signSwapPset failed: {e}")))?;
        check_signature_count(added, owned.len()).map_err(reject)?;
        for input in p.inputs_mut() {
            if let Some((pk, sig)) = input.partial_sigs.iter().next() {
                input.final_script_witness = Some(vec![sig.clone(), pk.to_bytes()]);
            }
        }
        Ok(p.to_string())
    }

    /// Journals the swap of `quote`, signed as `signed_pset`, as being
    /// submitted, and returns the record's id. Call it right before the PSET
    /// goes to SideSwap.
    ///
    /// The record keeps the quote id, the txid (an Elements txid leaves out
    /// the witnesses, so the PSET signed with SIGHASH_ALL already fixes it)
    /// and the wallet coins it spends, which no other transaction may spend
    /// until the swap settles. It keeps no transaction: SideSwap completes
    /// and broadcasts it.
    ///
    /// Refused with [`SwapRejectReason::InputReserved`], before anything is
    /// journaled, when a coin it spends went to another operation since the
    /// quote, one that may be on the network: the PSET never goes out.
    pub async fn journal_swap(&self, quote: &AcceptedQuote, signed_pset: &str) -> Result<String> {
        let p = PartiallySignedTransaction::from_str(signed_pset.trim())
            .map_err(|_| reject(SwapRejectReason::Unreadable))?;
        let tx = p.extract_tx().map_err(|_| reject(SwapRejectReason::Unreadable))?;
        let reserved = self.reserved_outpoints().await?;
        if tx.input.iter().any(|i| reserved.contains(&i.previous_output)) {
            return Err(reject(SwapRejectReason::InputReserved));
        }
        let inputs = tx
            .input
            .iter()
            .filter(|i| {
                let o = &i.previous_output;
                quote.offered_inputs.contains(&(o.txid.to_string(), o.vout))
            })
            .map(|i| outpoint_text(&i.previous_output))
            .collect();
        let summary = OperationSummary {
            destination: "SideSwap".to_owned(),
            asset_id: Some(quote.send_asset.clone()),
            amount_sat: quote.send_amount,
            fee_sat: quote.server_fee.saturating_add(quote.fixed_fee),
        };
        let op = self.ops().begin(OperationKind::AssetSwap, summary).await?;
        self.ops().attach(&op.local_id, Some(quote.quote_id.to_string()), None).await?;
        self.ops().record_swap_signed(&op.local_id, &tx.txid().to_string(), inputs).await?;
        self.ops().record_submitting(&op.local_id).await?;
        Ok(op.local_id)
    }

    /// What became of the submission of the swap `local_id`. See
    /// [`crate::sideswap::SwapSigner::journal_swap_outcome`].
    pub async fn journal_swap_outcome(&self, local_id: &str, submitted: std::result::Result<(), String>) {
        let _ = match submitted {
            Ok(()) => self.ops().record_submitted(local_id).await,
            Err(detail) => self.ops().record_unknown(local_id, &detail).await,
        };
    }
}

/// The signer signed each wallet input, and there was one to sign: a swap
/// without a wallet input delivers nothing.
fn check_signature_count(added: u32, owned: usize) -> std::result::Result<(), SwapRejectReason> {
    if owned > 0 && usize::try_from(added).ok() == Some(owned) {
        Ok(())
    } else {
        Err(SwapRejectReason::SignatureCount)
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use std::collections::{BTreeSet, HashMap};

    use lwk_wollet::elements::bitcoin::PublicKey;
    use lwk_wollet::elements::confidential::{AssetBlindingFactor, ValueBlindingFactor};
    use lwk_wollet::elements::hashes::Hash;
    use lwk_wollet::elements::pset::{Input, Output, PsbtSighashType};
    use lwk_wollet::elements::secp256k1_zkp::rand::{thread_rng, RngCore};
    use lwk_wollet::elements::secp256k1_zkp::{Secp256k1, SecretKey};
    use lwk_wollet::elements::{
        Address, AddressParams, AssetId, BlockHash, BlockHeader, LockTime, Script, Transaction, TxIn, TxMerkleNode,
        TxOut, TxOutSecrets, Txid,
    };
    use lwk_wollet::{Chain, DownloadTxResult, Update};

    use super::*;
    use crate::domain::{AppNetwork, WalletCredentials};
    use crate::testing::{block_on, FixedClock, MemoryKv};
    use crate::wallet::endpoints::EndpointResolver;

    pub(crate) const ABANDON: &str =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";

    /// A confidential UTXO and what it hides.
    #[derive(Clone)]
    pub(crate) struct Utxo {
        pub outpoint: OutPoint,
        pub txout: TxOut,
        pub secrets: TxOutSecrets,
    }

    pub(crate) type Wallet = LiquidWallet<MemoryKv, FixedClock>;

    /// A testnet wallet with no endpoints: nothing reaches the network.
    pub(crate) fn wallet() -> Wallet {
        let creds = WalletCredentials { mnemonic: ABANDON.into(), network: AppNetwork::Testnet };
        block_on(LiquidWallet::connect(
            &creds,
            MemoryKv::new(),
            FixedClock::new(1_000),
            EndpointResolver::new(Default::default(), 1),
        ))
        .unwrap()
    }

    pub(crate) fn lbtc(w: &Wallet) -> AssetId {
        AssetId::from_str(w.policy_asset()).unwrap()
    }

    pub(crate) fn usdt() -> AssetId {
        AssetId::from_slice(&[7; 32]).unwrap()
    }

    pub(crate) fn wallet_address(w: &Wallet, index: u32) -> Address {
        w.wollet.address(Some(index)).unwrap().address().clone()
    }

    /// An address outside the wallet, as the dealer's.
    pub(crate) fn dealer_address() -> Address {
        let secp = Secp256k1::new();
        let key = SecretKey::new(&mut thread_rng()).public_key(&secp);
        let blinding = SecretKey::new(&mut thread_rng()).public_key(&secp);
        Address::p2wpkh(&PublicKey::new(key), Some(blinding), &AddressParams::LIQUID_TESTNET)
    }

    /// A confidential output of `value` sats of `asset` to `address`, in a
    /// transaction of its own.
    fn confidential(address: &Address, asset: AssetId, value: u64) -> (Transaction, TxOutSecrets) {
        let input = TxOutSecrets::new(asset, AssetBlindingFactor::zero(), value, ValueBlindingFactor::zero());
        let (output, abf, vbf, _) = TxOut::new_not_last_confidential(
            &mut thread_rng(),
            &Secp256k1::new(),
            value,
            address.clone(),
            asset,
            &[input],
        )
        .unwrap();
        let mut seed = [0u8; 32];
        thread_rng().fill_bytes(&mut seed);
        let tx = Transaction {
            version: 2,
            lock_time: LockTime::ZERO,
            input: vec![TxIn { previous_output: OutPoint::new(Txid::from_byte_array(seed), 0), ..TxIn::default() }],
            output: vec![output],
        };
        (tx, TxOutSecrets::new(asset, abf, value, vbf))
    }

    /// Puts a confidential UTXO of `value` sats of `asset` at the wallet
    /// address `index`.
    pub(crate) fn fund(w: &mut Wallet, index: u32, asset: AssetId, value: u64) -> Utxo {
        let address = wallet_address(w, index);
        fund_address(w, &address, asset, value)
    }

    /// [`fund`] at `address`, one of the first of either chain.
    pub(crate) fn fund_address(w: &mut Wallet, address: &Address, asset: AssetId, value: u64) -> Utxo {
        let (tx, secrets) = confidential(address, asset, value);
        let txid = tx.txid();
        let outpoint = OutPoint { txid, vout: 0 };
        let txout = tx.output[0].clone();
        w.wollet
            .apply_update(Update {
                version: 2,
                wollet_status: w.wollet.status(),
                new_txs: DownloadTxResult { txs: vec![(txid, tx)], unblinds: vec![(outpoint, secrets)] },
                txid_height_new: vec![(txid, Some(1))],
                txid_height_delete: vec![],
                timestamps: vec![(1, 1000)],
                // The first addresses, as a sync knows them: LWK takes an
                // output as the wallet's only for a script it knows.
                scripts_with_blinding_pubkey: (0..10)
                    .flat_map(|i| [(Chain::External, i), (Chain::Internal, i)])
                    .map(|(chain, i)| {
                        let a = match chain {
                            Chain::External => wallet_address(w, i),
                            Chain::Internal => w.wollet.change(Some(i)).unwrap().address().clone(),
                        };
                        (chain, i.into(), a.script_pubkey(), a.blinding_pubkey)
                    })
                    .collect(),
                tip: BlockHeader {
                    version: 0,
                    prev_blockhash: BlockHash::all_zeros(),
                    merkle_root: TxMerkleNode::all_zeros(),
                    time: 1000,
                    height: 1,
                    ext: Default::default(),
                },
                unspent: vec![],
                last_unused: Default::default(),
            })
            .unwrap();
        Utxo { outpoint, txout, secrets }
    }

    /// A confidential UTXO of the dealer, outside the wallet.
    pub(crate) fn dealer_utxo(asset: AssetId, value: u64) -> Utxo {
        let (tx, secrets) = confidential(&dealer_address(), asset, value);
        Utxo { outpoint: OutPoint { txid: tx.txid(), vout: 0 }, txout: tx.output[0].clone(), secrets }
    }

    /// The PSET a dealer sends: `inputs` in, the blinded `outputs` out, and
    /// an explicit L-BTC fee, with the blind proofs SideSwap includes.
    pub(crate) fn swap_pset(
        inputs: &[&Utxo],
        outputs: &[(Address, AssetId, u64)],
        fee: u64,
        lbtc: AssetId,
    ) -> PartiallySignedTransaction {
        let mut p = PartiallySignedTransaction::new_v2();
        for utxo in inputs {
            let mut input = Input::from_prevout(utxo.outpoint);
            input.witness_utxo = Some(utxo.txout.clone());
            p.add_input(input);
        }
        for (address, asset, value) in outputs {
            let blinding = address.blinding_pubkey.map(PublicKey::new);
            let mut output = Output::new_explicit(address.script_pubkey(), *value, *asset, blinding);
            output.blinder_index = Some(0);
            p.add_output(output);
        }
        p.add_output(Output::new_explicit(Script::new(), fee, lbtc, None));
        let secrets: HashMap<usize, TxOutSecrets> =
            inputs.iter().enumerate().map(|(i, utxo)| (i, utxo.secrets)).collect();
        p.blind_last(&mut thread_rng(), &Secp256k1::new(), &secrets).unwrap();
        p
    }

    /// A wallet with 50 000 sats of L-BTC selling 20 000 of them for USDt,
    /// fee in USDt, and the dealer's USDt UTXO.
    pub(crate) struct Sale {
        pub w: Wallet,
        pub lbtc: AssetId,
        pub mine: Utxo,
        pub dealer: Utxo,
        pub quote: AcceptedQuote,
    }

    pub(crate) fn sale() -> Sale {
        let mut w = wallet();
        let lbtc = lbtc(&w);
        let mine = fund(&mut w, 0, lbtc, 50_000);
        let dealer = dealer_utxo(usdt(), 2_000_000);
        let quote = AcceptedQuote {
            quote_id: 7,
            send_asset: lbtc.to_string(),
            send_amount: 20_000,
            recv_asset: usdt().to_string(),
            recv_amount: 1_200_000,
            server_fee: 2_400,
            fixed_fee: 600,
            fee_asset: usdt().to_string(),
            expires_at_ms: u64::MAX,
            offered_inputs: BTreeSet::from([(mine.outpoint.txid.to_string(), mine.outpoint.vout)]),
        };
        Sale { w, lbtc, mine, dealer, quote }
    }

    /// The honest PSET of [`sale`]: 1 197 000 USDt and 30 000 sats of change
    /// to the wallet, 19 900 sats to the dealer, 100 sats of network fee.
    pub(crate) fn honest(s: &Sale) -> PartiallySignedTransaction {
        swap_pset(
            &[&s.mine, &s.dealer],
            &[
                (wallet_address(&s.w, 1), usdt(), 1_197_000),
                (wallet_address(&s.w, 2), s.lbtc, 30_000),
                (dealer_address(), s.lbtc, 19_900),
                (dealer_address(), usdt(), 803_000),
            ],
            100,
            s.lbtc,
        )
    }

    fn sign(s: &Sale, p: &PartiallySignedTransaction) -> Result<String> {
        s.w.sign_swap_pset(&p.to_string(), ABANDON, &s.quote)
    }

    fn rejected(reason: SwapRejectReason) -> Result<String> {
        Err(Error::SwapPsetRejected { reason })
    }

    /// (a)
    #[test]
    fn the_honest_swap_is_signed() {
        let s = sale();
        let signed = PartiallySignedTransaction::from_str(&sign(&s, &honest(&s)).unwrap()).unwrap();
        let mine = &signed.inputs()[0];
        assert_eq!(mine.partial_sigs.len(), 1);
        assert!(mine.final_script_witness.is_some());
        assert!(signed.inputs()[1].partial_sigs.is_empty(), "the dealer input is not the wallet's");
    }

    /// (b)
    #[test]
    fn a_redirected_receive_output_is_refused() {
        let s = sale();
        let p = swap_pset(
            &[&s.mine, &s.dealer],
            &[
                (dealer_address(), usdt(), 1_197_000),
                (wallet_address(&s.w, 2), s.lbtc, 30_000),
                (dealer_address(), s.lbtc, 19_900),
                (dealer_address(), usdt(), 803_000),
            ],
            100,
            s.lbtc,
        );
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::ReceiveTooLow));
    }

    /// (c)
    #[test]
    fn one_unit_short_is_refused() {
        let s = sale();
        let p = swap_pset(
            &[&s.mine, &s.dealer],
            &[
                (wallet_address(&s.w, 1), usdt(), 1_196_999),
                (wallet_address(&s.w, 2), s.lbtc, 30_000),
                (dealer_address(), s.lbtc, 19_900),
                (dealer_address(), usdt(), 803_001),
            ],
            100,
            s.lbtc,
        );
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::ReceiveTooLow));
    }

    /// (d)
    #[test]
    fn a_redirected_change_output_is_refused() {
        let s = sale();
        let p = swap_pset(
            &[&s.mine, &s.dealer],
            &[
                (wallet_address(&s.w, 1), usdt(), 1_197_000),
                (dealer_address(), s.lbtc, 30_000),
                (dealer_address(), s.lbtc, 19_900),
                (dealer_address(), usdt(), 803_000),
            ],
            100,
            s.lbtc,
        );
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::SendTooHigh));
    }

    /// (e)
    #[test]
    fn a_wallet_input_that_was_not_offered_is_refused() {
        let mut s = sale();
        let other = fund(&mut s.w, 3, s.lbtc, 10_000);
        let p = swap_pset(
            &[&s.mine, &other, &s.dealer],
            &[
                (wallet_address(&s.w, 1), usdt(), 1_197_000),
                (wallet_address(&s.w, 2), s.lbtc, 30_000),
                (dealer_address(), s.lbtc, 29_900),
                (dealer_address(), usdt(), 803_000),
            ],
            100,
            s.lbtc,
        );
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::InputNotOffered));
    }

    /// (f)
    #[test]
    fn a_wallet_input_without_sighash_all_is_refused() {
        let s = sale();
        let mut p = honest(&s);
        // SIGHASH_NONE | SIGHASH_ANYONECANPAY.
        p.inputs_mut()[0].sighash_type = Some(PsbtSighashType::from_u32(0x82));
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::UnsafeSighash));
    }

    /// (g)
    #[test]
    fn l_btc_beyond_the_network_fee_margin_is_refused() {
        let s = sale();
        let over = crate::sideswap::verify::MAX_SWAP_NETWORK_FEE_SAT + 1;
        let p = swap_pset(
            &[&s.mine, &s.dealer],
            &[
                (wallet_address(&s.w, 1), usdt(), 1_197_000),
                (wallet_address(&s.w, 2), s.lbtc, 30_000 - over),
                (dealer_address(), s.lbtc, 19_900 + over),
                (dealer_address(), usdt(), 803_000),
            ],
            100,
            s.lbtc,
        );
        assert_eq!(sign(&s, &p), rejected(SwapRejectReason::SendTooHigh));
    }

    /// (j)
    #[test]
    fn every_wallet_input_must_get_its_signature() {
        assert_eq!(check_signature_count(1, 1), Ok(()));
        assert_eq!(check_signature_count(0, 1), Err(SwapRejectReason::SignatureCount));
        assert_eq!(check_signature_count(2, 1), Err(SwapRejectReason::SignatureCount));
        assert_eq!(check_signature_count(0, 0), Err(SwapRejectReason::SignatureCount));
    }

    #[test]
    fn an_unreadable_pset_is_refused() {
        let s = sale();
        assert_eq!(s.w.sign_swap_pset("not a pset", ABANDON, &s.quote), rejected(SwapRejectReason::Unreadable));
    }

    mod end_to_end {
        use std::sync::Arc;

        use futures::lock::Mutex;

        use super::*;
        use crate::domain::{ChainId, LiquidUtxo, SendRequest};
        use crate::sideswap::{SwapService, SwapSigner};
        use crate::store::operations::{OperationState, OutgoingOperation, SpendKind};
        use crate::testing::sideswap::{FakeSideSwap, QuoteTerms, TakerSign, FAKE_SWAP_TXID};

        /// The wallet of [`sale`], signing and journaling for real.
        struct WalletSigner(Arc<Mutex<Wallet>>);

        impl SwapSigner for WalletSigner {
            async fn liquid_utxos(&self) -> Result<Vec<LiquidUtxo>> {
                self.0.lock().await.utxos().await
            }

            async fn swap_address(&self) -> Result<String> {
                Ok(wallet_address(&*self.0.lock().await, 1).to_string())
            }

            async fn sign_swap_pset(&self, pset_b64: &str, quote: &AcceptedQuote) -> Result<String> {
                self.0.lock().await.sign_swap_pset(pset_b64, ABANDON, quote)
            }

            async fn journal_swap(&self, quote: &AcceptedQuote, signed_pset: &str) -> Result<Option<String>> {
                Ok(Some(self.0.lock().await.journal_swap(quote, signed_pset).await?))
            }

            async fn journal_swap_outcome(&self, local_id: &str, submitted: std::result::Result<(), String>) {
                self.0.lock().await.journal_swap_outcome(local_id, submitted).await
            }
        }

        struct Run {
            fake: FakeSideSwap,
            clock: Arc<FixedClock>,
            svc: SwapService<FakeSideSwap, WalletSigner>,
            wallet: Arc<Mutex<Wallet>>,
            quote_id: u64,
        }

        impl Run {
            /// Every journal record of the wallet.
            fn journal(&self) -> Vec<OutgoingOperation> {
                block_on(async { self.wallet.lock().await.ops().list().await.unwrap() })
            }

            fn reserved(&self) -> Vec<OutPoint> {
                block_on(async { self.wallet.lock().await.reserved_outpoints().await.unwrap() })
            }

            fn blocking(&self) -> Option<OutgoingOperation> {
                block_on(async {
                    self.wallet.lock().await.ops().blocking(ChainId::Liquid, SpendKind::Swap).await.unwrap()
                })
            }
        }

        /// A quote of [`sale`] on the fake server, whose `get_quote` answers
        /// with `pset`.
        fn quoted(s: Sale, pset: &PartiallySignedTransaction) -> Run {
            let fake = FakeSideSwap::new();
            fake.add_market(&s.lbtc.to_string(), &usdt().to_string(), "Stablecoin");
            fake.set_quote(QuoteTerms::Success {
                base_amount: 20_000,
                quote_amount: 1_200_000,
                server_fee: 2_400,
                fixed_fee: 600,
                ttl: 30_000,
            });
            fake.inject_pset(&pset.to_string());
            let clock = Arc::new(FixedClock::new(1_000));
            let lbtc = s.lbtc.to_string();
            let wallet = Arc::new(Mutex::new(s.w));
            let mut svc = SwapService::new(fake.client(), WalletSigner(wallet.clone()), clock.clone());
            block_on(svc.start_quote(&lbtc, &usdt().to_string(), 20_000, 1_000)).unwrap();
            let quote_id = block_on(svc.next_quote()).unwrap().quote().unwrap().quote_id;
            Run { fake, clock, svc, wallet, quote_id }
        }

        #[test]
        fn the_honest_swap_is_signed_and_submitted() {
            let s = sale();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            let accepted = run.svc.accepted_quote(run.quote_id).unwrap().clone();
            assert_eq!((accepted.send_amount, accepted.recv_amount), (20_000, 1_200_000));
            assert_eq!(accepted.fee_asset, usdt().to_string(), "the market charges its fee in the quote asset");

            let txid = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap();

            assert_eq!(txid, FAKE_SWAP_TXID);
            let sent = run.fake.taker_sign_psets();
            assert_eq!(sent.len(), 1);
            let signed = PartiallySignedTransaction::from_str(&sent[0]).unwrap();
            assert_eq!(signed.inputs()[0].partial_sigs.len(), 1);
        }

        // The mobile app stops the quote stream when the user confirms, then
        // executes the quote on screen: it is still the accepted quote, and
        // it is executed once.
        #[test]
        fn a_quote_confirmed_after_its_stream_stopped_is_signed_once() {
            let s = sale();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            block_on(run.svc.stop_quote());

            let txid = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap();

            assert_eq!(txid, FAKE_SWAP_TXID);
            assert_eq!(run.fake.taker_sign_psets().len(), 1);
            let again = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();
            assert_eq!(again, Error::SwapPsetRejected { reason: SwapRejectReason::UnknownQuote });
            assert_eq!(run.fake.taker_sign_psets().len(), 1);
        }

        #[test]
        fn a_new_quote_forgets_the_quotes_of_the_last_one() {
            let s = sale();
            let lbtc = s.lbtc.to_string();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            block_on(run.svc.stop_quote());
            block_on(run.svc.start_quote(&lbtc, &usdt().to_string(), 20_000, 1_000)).unwrap();

            let err = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();

            assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::UnknownQuote });
            assert!(!run.fake.calls().iter().any(|c| c == "market.get_quote"));
        }

        #[test]
        fn a_submitted_swap_is_journaled_with_its_quote_txid_and_coins() {
            let s = sale();
            let mine = s.mine.outpoint;
            let pset = honest(&s);
            let mut run = quoted(s, &pset);

            block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap();

            let [op] = run.journal().try_into().unwrap();
            assert_eq!(op.kind, OperationKind::AssetSwap);
            assert_eq!(op.state, OperationState::Submitted);
            assert_eq!(op.quote_id, Some(run.quote_id.to_string()));
            assert_eq!(op.inputs, [format!("{}:{}", mine.txid, mine.vout)], "the wallet coin, not the dealer's");
            assert_eq!(op.raw_signed_tx, None, "SideSwap broadcasts it: nothing to send again");
            assert_eq!(
                op.txid,
                Some(pset.extract_tx().unwrap().txid().to_string()),
                "the signatures leave the txid as the PSET fixed it"
            );
            assert_eq!(op.summary.amount_sat, 20_000);
            assert_eq!(op.summary.fee_sat, 3_000);
            assert!(run.blocking().is_none(), "a submitted swap blocks nothing");
        }

        #[test]
        fn a_submission_whose_answer_never_comes_is_unknown_and_blocks_the_wallet() {
            for mode in [TakerSign::Timeout, TakerSign::Drop, TakerSign::Reject("busy".into())] {
                let s = sale();
                let mine = s.mine.outpoint;
                let pset = honest(&s);
                let mut run = quoted(s, &pset);
                run.fake.set_taker_sign(mode.clone());

                let err = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();

                assert!(matches!(err, Error::SubmissionUnknown { chain: ChainId::Liquid, .. }), "{mode:?}: {err:?}");
                let [op] = run.journal().try_into().unwrap();
                assert_eq!(op.state, OperationState::Unknown, "{mode:?}");
                assert!(op.detail.is_some(), "{mode:?}");
                assert_eq!(run.blocking().map(|o| o.local_id), Some(op.local_id), "{mode:?}");
                assert_eq!(run.reserved(), [mine], "{mode:?}: its coin stays reserved");
            }
        }

        /// Journals a Liquid send of `coin` whose broadcast timed out, as
        /// `LiquidWallet::submit_journaled` leaves it.
        async fn unknown_send(w: &Wallet, coin: OutPoint) {
            let ops = w.ops();
            let summary =
                OperationSummary { destination: "lq1".into(), asset_id: None, amount_sat: 1_000, fee_sat: 30 };
            let op = ops.begin(OperationKind::LiquidSend, summary).await.unwrap();
            ops.record_signed(&op.local_id, "t", vec![outpoint_text(&coin)], "00".into()).await.unwrap();
            ops.record_submitting(&op.local_id).await.unwrap();
            ops.record_unknown(&op.local_id, "timeout").await.unwrap();
        }

        // A send with an unknown outcome does not block a swap, and the
        // swap never offers, nor spends, the coin of that send.
        #[test]
        fn a_swap_after_an_unknown_send_offers_and_spends_only_the_other_coins() {
            let mut s = sale();
            // Smaller than the coin of the sale: smallest first, it would go
            // first.
            let held = fund(&mut s.w, 3, s.lbtc, 30_000);
            block_on(unknown_send(&s.w, held.outpoint));
            let mine = s.mine.outpoint;
            let pset = honest(&s);
            let mut run = quoted(s, &pset);

            let offered = &run.svc.accepted_quote(run.quote_id).unwrap().offered_inputs;
            assert_eq!(offered, &BTreeSet::from([(mine.txid.to_string(), mine.vout)]));
            assert!(run.blocking().is_none(), "an unknown send blocks no swap");
            block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap();

            let swap = run.journal().into_iter().find(|o| o.kind == OperationKind::AssetSwap).unwrap();
            assert_eq!(swap.inputs, [outpoint_text(&mine)]);
        }

        // A coin the quote offered went to a send since: the signed swap
        // never goes out, and nothing is journaled for it.
        #[test]
        fn a_swap_whose_coin_a_send_took_since_the_quote_is_never_sent() {
            let s = sale();
            let mine = s.mine.outpoint;
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            block_on(async { unknown_send(&*run.wallet.lock().await, mine).await });

            let err = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();

            assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::InputReserved });
            assert!(run.fake.taker_sign_psets().is_empty());
            assert_eq!(run.journal().iter().map(|o| o.kind).collect::<Vec<_>>(), [OperationKind::LiquidSend]);
        }

        // A swap with an unknown outcome blocks swaps only: a send and a
        // peg-out go on, and a send is never built from the coin of the swap.
        #[test]
        fn an_unknown_swap_blocks_swaps_only_and_a_send_never_spends_its_coin() {
            let s = sale();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            run.fake.set_taker_sign(TakerSign::Timeout);
            block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();
            let mut w = block_on(run.wallet.lock());
            let lbtc = lbtc(&w);
            let other = fund(&mut w, 3, lbtc, 30_000);

            let gate = |kind| block_on(w.ops().blocking(ChainId::Liquid, kind)).unwrap();
            assert!(gate(SpendKind::Swap).is_some());
            for kind in [SpendKind::Send, SpendKind::PegOut, SpendKind::PixWithdrawal] {
                assert!(gate(kind).is_none(), "{kind:?}");
            }
            let mut request = SendRequest::new(ChainId::Liquid, wallet_address(&w, 4).to_string(), 10_000);
            request.fee_rate_override_sat_per_vbyte = Some(0.1);
            let built = block_on(w.build_send(&request)).unwrap();
            let spent = PartiallySignedTransaction::from_str(&built.pset).unwrap();
            assert_eq!(crate::wallet::liquid::pset_inputs(&spent), [other.outpoint]);
        }

        #[test]
        fn a_refused_pset_journals_nothing() {
            let s = sale();
            let tampered = swap_pset(
                &[&s.mine, &s.dealer],
                &[
                    (dealer_address(), usdt(), 1_197_000),
                    (wallet_address(&s.w, 2), s.lbtc, 30_000),
                    (dealer_address(), s.lbtc, 19_900),
                    (dealer_address(), usdt(), 803_000),
                ],
                100,
                s.lbtc,
            );
            let mut run = quoted(s, &tampered);

            block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();

            assert!(run.journal().is_empty());
        }

        #[test]
        fn a_swap_killed_while_submitting_is_unknown_at_the_next_start() {
            let s = sale();
            let pset = honest(&s);
            let run = quoted(s, &pset);
            let quote = run.svc.accepted_quote(run.quote_id).unwrap().clone();
            let signed = block_on(async { run.wallet.lock().await.sign_swap_pset(&pset.to_string(), ABANDON, &quote) });

            let id = block_on(async { run.wallet.lock().await.journal_swap(&quote, &signed.unwrap()).await }).unwrap();
            assert_eq!(run.journal()[0].state, OperationState::Submitting);
            let moved = block_on(async { run.wallet.lock().await.ops().recover_interrupted().await }).unwrap();

            assert_eq!(
                moved.iter().map(|o| (&o.local_id, o.state)).collect::<Vec<_>>(),
                [(&id, OperationState::Unknown)]
            );
        }

        #[test]
        fn a_tampered_pset_is_refused_and_taker_sign_is_never_sent() {
            let s = sale();
            let tampered = swap_pset(
                &[&s.mine, &s.dealer],
                &[
                    (dealer_address(), usdt(), 1_197_000),
                    (wallet_address(&s.w, 2), s.lbtc, 30_000),
                    (dealer_address(), s.lbtc, 19_900),
                    (dealer_address(), usdt(), 803_000),
                ],
                100,
                s.lbtc,
            );
            let mut run = quoted(s, &tampered);

            let err = block_on(run.svc.execute_swap_authorized(run.quote_id, &|| Ok(()))).unwrap_err();

            assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::ReceiveTooLow });
            assert!(run.fake.taker_sign_psets().is_empty());
            assert!(!run.fake.calls().iter().any(|c| c == "market.taker_sign"));
        }

        /// (h)
        #[test]
        fn a_quote_the_user_did_not_accept_is_refused_before_its_pset() {
            let s = sale();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);

            let err = block_on(run.svc.execute_swap_authorized(run.quote_id + 1, &|| Ok(()))).unwrap_err();

            assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::UnknownQuote });
            assert!(!run.fake.calls().iter().any(|c| c == "market.get_quote"));
        }

        /// (i)
        #[test]
        fn an_expired_quote_is_refused_before_its_pset() {
            let s = sale();
            let pset = honest(&s);
            let mut run = quoted(s, &pset);
            run.clock.advance(30_000);

            let err = block_on(run.svc.execute_swap(run.quote_id)).unwrap_err();

            assert_eq!(err, Error::SwapPsetRejected { reason: SwapRejectReason::QuoteExpired });
            assert!(!run.fake.calls().iter().any(|c| c == "market.get_quote"));
        }
    }
}
