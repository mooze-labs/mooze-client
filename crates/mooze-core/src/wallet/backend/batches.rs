//! The Electrum connection the BDK client scans Bitcoin through.
//!
//! The BDK client asks for one transaction at a time, a round trip each: on
//! a long history that is most of the wait, and a scan that runs out of time
//! starts over. It also asks for every header and every proof in one batch,
//! which `electrum-client` answers with memory that grows with the square of
//! the batch.
//!
//! [`Batches`] sits between the two. When a scan reads the histories of some
//! scripts, it downloads the transactions they name, many in each round
//! trip, before the BDK client asks for them. [`Downloads`] keeps them when
//! the connection goes, so the next scan goes on from there.
//!
//! [`super::liquid_batches`] does the same for Liquid.

use std::borrow::Borrow;
use std::collections::{HashMap, HashSet};
use std::hash::Hash;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use bdk_electrum::electrum_client::{
    Batch, BroadcastPackageRes, ElectrumApi, Error, EstimationMode, GetBalanceRes, GetHeadersRes, GetHistoryRes,
    GetMerkleRes, ListUnspentRes, MempoolInfoRes, Param, RawHeaderNotification, ScriptStatus, ServerFeaturesRes,
    TxidFromPosRes,
};
use bdk_wallet::bitcoin::{Script, Transaction, Txid};

use crate::wallet::progress::ScanProgress;

type Answer<T> = std::result::Result<T, Error>;

/// Transactions in one batch.
const TX_BATCH: usize = 100;

/// Headers or proofs in one batch. `electrum-client` 0.25.2 queues a message
/// to every request that still waits, at each answer: 8,000 requests in one
/// batch take 1.4 GB, and 500 take 6 MB.
pub(super) const PROOF_BATCH: usize = 500;

/// The error of a closed connection.
pub(super) const GIVEN_UP: &str = "the connection was given up";

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Transactions that scans downloaded and the wallet does not hold yet, by
/// txid. Clones share them.
#[derive(Clone)]
pub struct Downloads<I = Txid, T = Transaction>(Arc<Mutex<HashMap<I, T>>>);

impl<I, T> Default for Downloads<I, T> {
    fn default() -> Self {
        Self(Arc::default())
    }
}

impl<I: Copy + Eq + Hash, T: Clone> Downloads<I, T> {
    /// Downloads `txids`, a batch at a time.
    ///
    /// `get` asks the server for one batch, `txid` names a transaction, and
    /// `fail` makes the error of a wrong answer.
    pub(super) fn add<E>(
        &self,
        txids: &[I],
        txid: impl Fn(&T) -> I,
        fail: impl Fn(String) -> E,
        get: impl Fn(&[I]) -> std::result::Result<Vec<T>, E>,
    ) -> std::result::Result<(), E> {
        for batch in txids.chunks(TX_BATCH) {
            let txs = get(batch)?;
            // The server may be another one at the next scan, so what it
            // says is checked before it is kept.
            if !txs.iter().map(&txid).eq(batch.iter().copied()) {
                return Err(fail("the server answered with another transaction".into()));
            }
            lock(&self.0).extend(batch.iter().copied().zip(txs));
        }
        Ok(())
    }

    pub(super) fn get(&self, txid: &I) -> Option<T> {
        lock(&self.0).get(txid).cloned()
    }

    /// Those of `txids` that are not here, once each.
    pub(super) fn missing(&self, txids: impl IntoIterator<Item = I>) -> Vec<I> {
        let downloads = lock(&self.0);
        let mut seen = HashSet::new();
        txids.into_iter().filter(|txid| !downloads.contains_key(txid) && seen.insert(*txid)).collect()
    }

    /// Lets go of them all, and tells which they were.
    pub(crate) fn clear(&self) -> impl Iterator<Item = I> {
        std::mem::take(&mut *lock(&self.0)).into_keys()
    }

    #[cfg(test)]
    pub(crate) fn is_empty(&self) -> bool {
        lock(&self.0).is_empty()
    }
}

/// See the module.
pub(super) struct Batches<E> {
    server: E,
    downloads: Downloads,
    /// Transactions the BDK client of this connection holds.
    held: Mutex<HashSet<Txid>>,
    closed: AtomicBool,
    /// Who follows the scan that runs.
    progress: Mutex<ScanProgress>,
}

impl<E: ElectrumApi> Batches<E> {
    pub(super) fn new(server: E, downloads: Downloads) -> Self {
        Self { server, downloads, held: Mutex::default(), closed: AtomicBool::new(false), progress: Mutex::default() }
    }

    /// Tells `progress` how far the next scans are.
    pub(super) fn follow(&self, progress: ScanProgress) {
        *lock(&self.progress) = progress;
    }

    /// The server answered about `scripts` more addresses, or about the
    /// transactions of those before. Nobody hears of a scan given up:
    /// another one took its place.
    fn answered(&self, scripts: usize) {
        if !self.closed.load(Ordering::Relaxed) {
            lock(&self.progress).add(scripts);
        }
    }

    /// Refuses every later request. A scan that nobody waits for any more
    /// still runs on its thread: this ends it at its next request.
    pub(super) fn close(&self) {
        self.closed.store(true, Ordering::Relaxed);
    }

    /// Leaves `txids` out of the downloads: the BDK client holds them.
    pub(super) fn hold(&self, txids: impl IntoIterator<Item = Txid>) {
        lock(&self.held).extend(txids);
    }

    /// Lets go of the downloads, once the wallet has stored them.
    pub(super) fn settle(&self) {
        self.hold(self.downloads.clear());
    }

    /// Downloads those of `txids` that are in neither place.
    pub(super) fn download(&self, txids: impl IntoIterator<Item = Txid>) -> Answer<()> {
        let mut missing = self.downloads.missing(txids);
        let held = lock(&self.held);
        missing.retain(|txid| !held.contains(txid));
        drop(held);
        let get = |batch: &[Txid]| {
            let txs = self.server()?.batch_transaction_get(batch)?;
            self.answered(0);
            Ok(txs)
        };
        self.downloads.add(&missing, Transaction::compute_txid, Error::Message, get)
    }

    fn server(&self) -> Answer<&E> {
        match self.closed.load(Ordering::Relaxed) {
            true => Err(Error::Message(GIVEN_UP.into())),
            false => Ok(&self.server),
        }
    }
}

impl<E: ElectrumApi> ElectrumApi for Batches<E> {
    fn transaction_get(&self, txid: &Txid) -> Answer<Transaction> {
        match self.downloads.get(txid) {
            Some(tx) => Ok(tx),
            None => self.server()?.transaction_get(txid),
        }
    }

    fn batch_script_get_history<'s, I>(&self, scripts: I) -> Answer<Vec<Vec<GetHistoryRes>>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<&'s Script>,
    {
        let histories = self.server()?.batch_script_get_history(scripts)?;
        self.answered(histories.len());
        self.download(histories.iter().flatten().map(|entry| entry.tx_hash))?;
        Ok(histories)
    }

    fn batch_block_header_raw<I>(&self, heights: I) -> Answer<Vec<Vec<u8>>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<u32>,
    {
        let heights: Vec<u32> = heights.into_iter().map(|h| *h.borrow()).collect();
        let mut headers = Vec::with_capacity(heights.len());
        for batch in heights.chunks(PROOF_BATCH) {
            headers.extend(self.server()?.batch_block_header_raw(batch)?);
            self.answered(0);
        }
        Ok(headers)
    }

    fn batch_transaction_get_merkle<I>(&self, txids_and_heights: I) -> Answer<Vec<GetMerkleRes>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<(Txid, usize)>,
    {
        let asked: Vec<(Txid, usize)> = txids_and_heights.into_iter().map(|a| *a.borrow()).collect();
        let mut proofs = Vec::with_capacity(asked.len());
        for batch in asked.chunks(PROOF_BATCH) {
            proofs.extend(self.server()?.batch_transaction_get_merkle(batch)?);
            self.answered(0);
        }
        Ok(proofs)
    }

    // The rest goes to the server as it is.

    fn raw_call(&self, method: &str, params: impl IntoIterator<Item = Param>) -> Answer<serde_json::Value> {
        self.server()?.raw_call(method, params)
    }

    fn batch_call(&self, batch: &Batch) -> Answer<Vec<serde_json::Value>> {
        self.server()?.batch_call(batch)
    }

    fn block_headers_subscribe_raw(&self) -> Answer<RawHeaderNotification> {
        self.server()?.block_headers_subscribe_raw()
    }

    fn block_headers_pop_raw(&self) -> Answer<Option<RawHeaderNotification>> {
        self.server()?.block_headers_pop_raw()
    }

    fn block_header_raw(&self, height: usize) -> Answer<Vec<u8>> {
        self.server()?.block_header_raw(height)
    }

    fn block_headers(&self, start_height: usize, count: usize) -> Answer<GetHeadersRes> {
        self.server()?.block_headers(start_height, count)
    }

    fn estimate_fee(&self, number: usize, mode: Option<EstimationMode>) -> Answer<f64> {
        self.server()?.estimate_fee(number, mode)
    }

    fn relay_fee(&self) -> Answer<f64> {
        self.server()?.relay_fee()
    }

    fn script_subscribe(&self, script: &Script) -> Answer<Option<ScriptStatus>> {
        self.server()?.script_subscribe(script)
    }

    fn batch_script_subscribe<'s, I>(&self, scripts: I) -> Answer<Vec<Option<ScriptStatus>>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<&'s Script>,
    {
        self.server()?.batch_script_subscribe(scripts)
    }

    fn script_unsubscribe(&self, script: &Script) -> Answer<bool> {
        self.server()?.script_unsubscribe(script)
    }

    fn script_pop(&self, script: &Script) -> Answer<Option<ScriptStatus>> {
        self.server()?.script_pop(script)
    }

    fn script_get_balance(&self, script: &Script) -> Answer<GetBalanceRes> {
        self.server()?.script_get_balance(script)
    }

    fn batch_script_get_balance<'s, I>(&self, scripts: I) -> Answer<Vec<GetBalanceRes>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<&'s Script>,
    {
        self.server()?.batch_script_get_balance(scripts)
    }

    fn script_get_history(&self, script: &Script) -> Answer<Vec<GetHistoryRes>> {
        self.server()?.script_get_history(script)
    }

    fn script_list_unspent(&self, script: &Script) -> Answer<Vec<ListUnspentRes>> {
        self.server()?.script_list_unspent(script)
    }

    fn batch_script_list_unspent<'s, I>(&self, scripts: I) -> Answer<Vec<Vec<ListUnspentRes>>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<&'s Script>,
    {
        self.server()?.batch_script_list_unspent(scripts)
    }

    fn transaction_get_raw(&self, txid: &Txid) -> Answer<Vec<u8>> {
        self.server()?.transaction_get_raw(txid)
    }

    fn batch_transaction_get_raw<'t, I>(&self, txids: I) -> Answer<Vec<Vec<u8>>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<&'t Txid>,
    {
        self.server()?.batch_transaction_get_raw(txids)
    }

    fn batch_estimate_fee<I>(&self, numbers: I) -> Answer<Vec<f64>>
    where
        I: IntoIterator + Clone,
        I::Item: Borrow<usize>,
    {
        self.server()?.batch_estimate_fee(numbers)
    }

    fn transaction_broadcast_raw(&self, raw_tx: &[u8]) -> Answer<Txid> {
        self.server()?.transaction_broadcast_raw(raw_tx)
    }

    fn transaction_broadcast_package_raw<T: AsRef<[u8]>>(&self, raw_txs: &[T]) -> Answer<BroadcastPackageRes> {
        self.server()?.transaction_broadcast_package_raw(raw_txs)
    }

    fn transaction_get_merkle(&self, txid: &Txid, height: usize) -> Answer<GetMerkleRes> {
        self.server()?.transaction_get_merkle(txid, height)
    }

    fn txid_from_pos(&self, height: usize, tx_pos: usize) -> Answer<Txid> {
        self.server()?.txid_from_pos(height, tx_pos)
    }

    fn txid_from_pos_with_merkle(&self, height: usize, tx_pos: usize) -> Answer<TxidFromPosRes> {
        self.server()?.txid_from_pos_with_merkle(height, tx_pos)
    }

    fn server_features(&self) -> Answer<ServerFeaturesRes> {
        self.server()?.server_features()
    }

    fn mempool_get_info(&self) -> Answer<MempoolInfoRes> {
        self.server()?.mempool_get_info()
    }

    fn ping(&self) -> Answer<()> {
        self.server()?.ping()
    }

    fn calls_made(&self) -> Answer<usize> {
        self.server()?.calls_made()
    }
}

#[cfg(test)]
mod tests {
    use bdk_electrum::electrum_client::{Client, ConfigBuilder};
    use bdk_wallet::bitcoin::consensus::encode::serialize_hex;
    use bdk_wallet::bitcoin::hashes::Hash;
    use bdk_wallet::bitcoin::{absolute, transaction, Amount, OutPoint, ScriptBuf, TxIn, TxOut};
    use serde_json::json;

    use super::*;
    use crate::testing::net::FakeElectrum;

    fn connect(electrum: &FakeElectrum, downloads: &Downloads) -> Batches<Client> {
        let config = ConfigBuilder::new().retry(0).build();
        Batches::new(Client::from_config(&electrum.url(), config).unwrap(), downloads.clone())
    }

    /// A transaction of its own for each `seed`.
    fn tx(seed: u32) -> Transaction {
        Transaction {
            version: transaction::Version::TWO,
            lock_time: absolute::LockTime::ZERO,
            input: vec![TxIn { previous_output: OutPoint::new(Txid::all_zeros(), seed), ..Default::default() }],
            output: vec![TxOut { value: Amount::from_sat(1_000), script_pubkey: ScriptBuf::new() }],
        }
    }

    /// Puts `count` transactions on the network. Gives their txids.
    fn known(electrum: &FakeElectrum, count: u32) -> Vec<Txid> {
        let raw = |seed| bdk_wallet::bitcoin::consensus::encode::serialize(&tx(seed));
        (0..count).map(|seed| electrum.add_known_tx(&raw(seed)).parse().unwrap()).collect()
    }

    /// Round trips `run` takes.
    fn trips(client: &Batches<Client>, run: impl FnOnce()) -> usize {
        let before = client.calls_made().unwrap();
        run();
        client.calls_made().unwrap() - before
    }

    #[test]
    fn a_download_asks_once_for_each_transaction_and_100_at_a_time() {
        let electrum = FakeElectrum::bitcoin();
        let txids = known(&electrum, 250);
        let client = connect(&electrum, &Downloads::default());

        let twice = || txids.iter().chain(&txids).copied();
        assert_eq!(trips(&client, || client.download(twice()).unwrap()), 3);
        assert_eq!(trips(&client, || client.download(twice()).unwrap()), 0);
        assert_eq!(trips(&client, || assert_eq!(client.transaction_get(&txids[7]).unwrap(), tx(7))), 0);
    }

    #[test]
    fn the_downloads_outlive_the_connection_until_the_wallet_stores_them() {
        let electrum = FakeElectrum::bitcoin();
        let txids = known(&electrum, 3);
        let downloads = Downloads::default();
        connect(&electrum, &downloads).download(txids.clone()).unwrap();

        let client = connect(&electrum, &downloads);
        assert_eq!(trips(&client, || client.download(txids.clone()).unwrap()), 0);
        client.settle();
        assert!(downloads.is_empty());
        // The BDK client of this connection holds them from here on.
        assert_eq!(trips(&client, || client.download(txids.clone()).unwrap()), 0);
    }

    #[test]
    fn a_transaction_of_another_txid_is_not_kept() {
        let electrum = FakeElectrum::bitcoin();
        electrum.on("blockchain.transaction.get", |_| Ok(json!(serialize_hex(&tx(1)))));
        let downloads = Downloads::default();
        let err = connect(&electrum, &downloads).download([tx(2).compute_txid()]).unwrap_err();
        assert!(err.to_string().contains("another transaction"), "{err}");
        assert!(downloads.is_empty());
    }

    #[test]
    fn headers_and_proofs_go_500_at_a_time_and_come_back_in_order() {
        let electrum = FakeElectrum::bitcoin();
        electrum.on("blockchain.block.header", |p| Ok(json!(format!("{:08x}", p[0].as_u64().unwrap()))));
        electrum
            .on("blockchain.transaction.get_merkle", |p| Ok(json!({ "block_height": p[1], "pos": 0, "merkle": [] })));
        let client = connect(&electrum, &Downloads::default());

        let headers = || client.batch_block_header_raw(0..1_200).unwrap();
        assert_eq!(headers(), (0..1_200_u32).map(|h| h.to_be_bytes().to_vec()).collect::<Vec<_>>());
        assert_eq!(trips(&client, || drop(headers())), 3);

        let asked: Vec<(Txid, usize)> = (0..1_200).map(|height| (Txid::all_zeros(), height)).collect();
        let proofs = || client.batch_transaction_get_merkle(&asked).unwrap();
        assert!(proofs().iter().map(|p| p.block_height).eq(0..1_200));
        assert_eq!(trips(&client, || drop(proofs())), 3);
        assert_eq!(trips(&client, || drop(client.batch_transaction_get_merkle(&asked[..0]))), 0);
    }

    #[test]
    fn a_closed_connection_asks_nothing_more() {
        let electrum = FakeElectrum::bitcoin();
        let txids = known(&electrum, 1);
        let client = connect(&electrum, &Downloads::default());
        let before = electrum.requests().len();
        client.close();

        assert!(client.block_headers_subscribe().is_err());
        assert!(client.download(txids).is_err());
        assert!(client.batch_block_header_raw([1]).is_err());
        assert_eq!(electrum.requests().len(), before);
    }
}
