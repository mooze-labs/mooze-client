//! The Electrum connection LWK scans Liquid through.
//!
//! LWK asks for every new transaction in one batch, and for every new header
//! in another. `electrum-client` answers a batch with memory that grows with
//! its square, and a scan that runs out of time in the middle of one loses
//! it whole. On Liquid that is most of an import: a transaction takes about
//! 15 KB, for its proofs.
//!
//! [`LiquidBatches`] sits between the two, asks for less at a time, and
//! keeps only what the wallet reads. [`Downloads`] keeps the transactions
//! when the connection goes, so the next scan goes on from there. Of the
//! addresses it asks for more at a time, see [`LookAhead`]. See
//! [`super::batches`] for Bitcoin.

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use lwk_wollet::clients::blocking::BlockchainBackend;
use lwk_wollet::elements::{BlockHash, BlockHeader, Script, Transaction, Txid};
use lwk_wollet::{Error, History};

use super::batches::{Downloads, GIVEN_UP, PROOF_BATCH};
use super::look_ahead::LookAhead;
use crate::wallet::progress::{ScanProgress, ScanStep};

type Answer<T> = std::result::Result<T, Error>;

/// The [`Downloads`] of a Liquid wallet.
pub type LiquidDownloads = Downloads<Txid, Transaction>;

/// See the module.
pub(super) struct LiquidBatches<B> {
    server: B,
    downloads: LiquidDownloads,
    closed: Arc<AtomicBool>,
    /// Of the scan that runs. `None` asks only what LWK asks.
    ahead: RefCell<Option<LookAhead>>,
    progress: ScanProgress,
}

/// Leaves out the surjection proofs. The network checks them, and nothing
/// reads them after that, but each takes 8 KB of memory whatever its size:
/// with them, a wallet takes three times the memory of its transactions. The
/// proofs of the amounts stay, as they open the outputs.
fn without_surjection_proofs(mut tx: Transaction) -> Transaction {
    for output in &mut tx.output {
        output.witness.surjection_proof = None;
    }
    tx
}

impl<B: BlockchainBackend> LiquidBatches<B> {
    /// Refuses every request once `closed` is set. A scan that nobody waits
    /// for any more still runs on its thread, and holds this whole: the flag
    /// ends it at its next request.
    pub(super) fn new(server: B, downloads: LiquidDownloads, closed: Arc<AtomicBool>) -> Self {
        Self { server, downloads, closed, ahead: RefCell::default(), progress: ScanProgress::default() }
    }

    /// Gets ready for a scan: what it asks next, and who follows it.
    pub(super) fn prepare(&mut self, ahead: Option<LookAhead>, progress: ScanProgress) {
        self.ahead = RefCell::new(ahead);
        self.progress = progress;
    }

    /// Tells how far the scan is, unless another one took its place.
    fn report(&self, tell: impl FnOnce(&ScanProgress)) {
        if !self.closed.load(Ordering::Relaxed) {
            tell(&self.progress);
        }
    }

    fn open(&self) -> Answer<()> {
        match self.closed.load(Ordering::Relaxed) {
            true => Err(Error::Generic(GIVEN_UP.into())),
            false => Ok(()),
        }
    }
}

impl<B: BlockchainBackend> BlockchainBackend for LiquidBatches<B> {
    fn tip(&mut self) -> Answer<BlockHeader> {
        self.open()?;
        self.server.tip()
    }

    fn broadcast(&self, tx: &Transaction) -> Answer<Txid> {
        self.open()?;
        self.server.broadcast(tx)
    }

    fn get_transactions(&self, txids: &[Txid]) -> Answer<Vec<Transaction>> {
        let missing = self.downloads.missing(txids.iter().copied());
        let total = txids.len();
        self.report(|p| p.at(ScanStep::Transactions, total.saturating_sub(missing.len()), Some(total)));
        self.downloads.add(&missing, Transaction::txid, Error::Generic, |batch| {
            self.open()?;
            let txs = self.server.get_transactions(batch)?;
            self.report(|p| p.add(batch.len()));
            Ok(txs.into_iter().map(without_surjection_proofs).collect())
        })?;
        let txs = txids.iter().map(|txid| self.downloads.get(txid).ok_or(Error::MissingTransaction)).collect();
        // LWK opens their amounts next, and asks for nothing meanwhile.
        self.report(|p| p.at(ScanStep::Opening, total, None));
        txs
    }

    fn get_headers(&self, heights: &[u32], hashes: &HashMap<u32, BlockHash>) -> Answer<Vec<BlockHeader>> {
        let mut headers = Vec::with_capacity(heights.len());
        for batch in heights.chunks(PROOF_BATCH) {
            self.open()?;
            self.report(ScanProgress::asking);
            headers.extend(self.server.get_headers(batch, hashes)?);
        }
        Ok(headers)
    }

    fn get_scripts_history(&self, scripts: &[&Script]) -> Answer<Vec<Vec<History>>> {
        self.open()?;
        let mut ahead = self.ahead.borrow_mut();
        let Some(ahead) = ahead.as_mut() else { return self.server.get_scripts_history(scripts) };
        if let Some(histories) = ahead.answer(scripts) {
            return Ok(histories);
        }
        let more = ahead.after(scripts);
        let asked: Vec<&Script> = scripts.iter().copied().chain(&more).collect();
        let mut histories = self.server.get_scripts_history(&asked)?;
        if histories.len() != asked.len() {
            return Err(Error::Generic("the server answered about other addresses".into()));
        }
        self.report(|p| p.add(histories.len()));
        let rest = histories.split_off(scripts.len());
        ahead.keep(more.into_iter().zip(rest));
        Ok(histories)
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use lwk_wollet::elements::hashes::Hash;
    use lwk_wollet::elements::{BlockExtData, LockTime, OutPoint, TxIn, TxMerkleNode};
    use lwk_wollet::{Chain, Wollet, WolletBuilder};

    use super::*;
    use crate::domain::AppNetwork;
    use crate::wallet::backend::Scripts;
    use crate::wallet::descriptors::{liquid_descriptor, liquid_network};
    use crate::wallet::progress::ScanPoint;

    /// A transaction of its own for each `seed`.
    fn tx(seed: u32) -> Transaction {
        let input = TxIn { previous_output: OutPoint::new(Txid::all_zeros(), seed), ..Default::default() };
        Transaction { version: 2, lock_time: LockTime::ZERO, input: vec![input], output: vec![] }
    }

    fn header(height: u32) -> BlockHeader {
        BlockHeader {
            version: 0,
            prev_blockhash: BlockHash::all_zeros(),
            merkle_root: TxMerkleNode::all_zeros(),
            time: 0,
            height,
            ext: BlockExtData::default(),
        }
    }

    /// A server that knows the transactions of the seeds below 1,000, and
    /// writes down how much each request asks for.
    #[derive(Default)]
    struct Server {
        asked: RefCell<Vec<usize>>,
        /// Answers every request for transactions with this one.
        only: Option<Transaction>,
        /// The payment to each address.
        paid: HashMap<Script, History>,
        /// How many addresses each request asks about.
        walked: RefCell<Vec<usize>>,
        /// How far the scan was at each request.
        progress: ScanProgress,
        heard: RefCell<Vec<Option<ScanPoint>>>,
    }

    impl Server {
        fn asks(&self, count: usize) {
            self.asked.borrow_mut().push(count);
            self.heard.borrow_mut().push(self.progress.point());
        }
    }

    impl BlockchainBackend for Server {
        fn tip(&mut self) -> Answer<BlockHeader> {
            self.asks(1);
            Ok(header(0))
        }

        fn broadcast(&self, tx: &Transaction) -> Answer<Txid> {
            self.asks(1);
            Ok(tx.txid())
        }

        fn get_transactions(&self, txids: &[Txid]) -> Answer<Vec<Transaction>> {
            self.asks(txids.len());
            let known: HashMap<Txid, Transaction> = (0..1_000).map(|seed| (tx(seed).txid(), tx(seed))).collect();
            Ok(txids.iter().map(|txid| self.only.clone().unwrap_or_else(|| known[txid].clone())).collect())
        }

        fn get_headers(&self, heights: &[u32], _: &HashMap<u32, BlockHash>) -> Answer<Vec<BlockHeader>> {
            self.asks(heights.len());
            Ok(heights.iter().map(|h| header(*h)).collect())
        }

        fn get_scripts_history(&self, scripts: &[&Script]) -> Answer<Vec<Vec<History>>> {
            self.asks(scripts.len());
            self.walked.borrow_mut().push(scripts.len());
            Ok(scripts.iter().map(|script| self.paid.get(*script).cloned().into_iter().collect()).collect())
        }
    }

    fn connect(server: Server, downloads: &LiquidDownloads) -> LiquidBatches<Server> {
        LiquidBatches::new(server, downloads.clone(), Arc::default())
    }

    /// What `client` asked of the server since the last time.
    fn asked(client: &LiquidBatches<Server>) -> Vec<usize> {
        client.server.asked.take()
    }

    /// A wallet that never scanned, and a server with a payment to each of
    /// its first `used` addresses.
    fn wallet(used: u32) -> (Wollet, Server) {
        const PHRASE: &str =
            "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";
        let descriptor = liquid_descriptor(PHRASE, AppNetwork::Testnet).unwrap();
        let payment = |seed: u32| {
            let (txid, height) = (tx(seed).txid(), 1 + seed as i32);
            History { txid, height, block_hash: None, block_timestamp: None, v: 0 }
        };
        let script = |index| descriptor.script_pubkey(Chain::External, index).unwrap();
        let paid = (0..used).map(|index| (script(index), payment(index))).collect();
        let wollet = WolletBuilder::new(liquid_network(AppNetwork::Testnet), descriptor.clone()).build().unwrap();
        (wollet, Server { paid, ..Default::default() })
    }

    /// Scans `wollet`, and tells how many addresses each request asked about.
    fn scan(wollet: &mut Wollet, client: &mut LiquidBatches<Server>, ahead: Option<LookAhead>) -> Vec<usize> {
        client.prepare(ahead, client.server.progress.clone());
        if let Some(mut update) = client.full_scan(&wollet.state()).unwrap() {
            // They pay nothing that a wallet could keep.
            update.new_txs.txs.clear();
            wollet.apply_update(update).unwrap();
        }
        client.server.walked.take()
    }

    #[test]
    fn the_look_ahead_finds_what_lwk_alone_finds_in_fewer_requests() {
        // Each chain ends with a batch of unused addresses, and the change
        // one is that batch alone.
        for (used, alone, first, later) in [
            (0, 2, vec![20, 20], vec![20, 20]),
            (1, 3, vec![20, 20, 20], vec![40, 20]),
            (20, 3, vec![20, 20, 20], vec![40, 20]),
            (21, 4, vec![20, 20, 40, 20], vec![60, 20]),
            (450, 25, vec![20, 20, 40, 80, 160, 200, 20], vec![200, 200, 80, 20]),
        ] {
            let (mut wollet, server) = wallet(used);
            let mut client = connect(server, &LiquidDownloads::default());
            for _ in 0..2 {
                assert_eq!(scan(&mut wollet, &mut client, None), vec![20; alone], "{used} used");
                assert_eq!(wollet.address(None).unwrap().index(), used);
            }

            let (mut wollet, server) = wallet(used);
            let mut client = connect(server, &LiquidDownloads::default());
            let scripts = Scripts::default();
            for asked in [first, later] {
                let ahead = LookAhead::of(&wollet, scripts.clone());
                assert_eq!(scan(&mut wollet, &mut client, ahead), asked, "{used} used");
                assert_eq!(wollet.address(None).unwrap().index(), used);
            }
        }
    }

    #[test]
    fn a_first_scan_tells_how_far_it_is() {
        let (mut wollet, server) = wallet(150);
        let mut client = connect(server, &LiquidDownloads::default());
        let progress = client.server.progress.clone();
        let running = progress.begin();
        let ahead = LookAhead::of(&wollet, Scripts::default());
        scan(&mut wollet, &mut client, ahead);

        let heard: Vec<_> = client.server.heard.take().into_iter().map(|point| point.unwrap()).collect();
        let at = |step, done, total| ScanPoint { step, done, total };
        let addresses = [0, 20, 40, 80, 160].map(|done| at(ScanStep::Addresses, done, None));
        assert_eq!(heard[..5], addresses);
        // The tip, between the two.
        assert_eq!(heard[6].step, ScanStep::Addresses);
        let txs = [0, 100].map(|done| at(ScanStep::Transactions, done, Some(150)));
        assert_eq!(heard[7..9], txs);
        assert_eq!(heard[9..], [at(ScanStep::Opening, 150, None)], "the headers come last");

        // Given up: the scan that took its place is the one to follow.
        client.closed.store(true, Ordering::Relaxed);
        progress.at(ScanStep::Addresses, 0, None);
        client.report(|p| p.add(20));
        assert_eq!(progress.point().unwrap().done, 0);
        drop(running);
        assert_eq!(progress.point(), None);
    }

    #[test]
    fn transactions_come_100_at_a_time_and_in_the_order_asked() {
        let client = connect(Server::default(), &LiquidDownloads::default());
        let txs: Vec<Transaction> = (0..250).rev().map(tx).collect();
        let txids: Vec<Txid> = txs.iter().map(Transaction::txid).collect();
        assert_eq!(client.get_transactions(&txids).unwrap(), txs);
        assert_eq!(asked(&client), [100, 100, 50]);
    }

    #[test]
    fn the_next_connection_asks_only_for_what_is_missing() {
        let downloads = LiquidDownloads::default();
        let first = connect(Server::default(), &downloads);
        first.get_transactions(&[tx(1).txid(), tx(2).txid()]).unwrap();

        let next = connect(Server::default(), &downloads);
        let txids = [tx(3).txid(), tx(1).txid()];
        assert_eq!(next.get_transactions(&txids).unwrap(), [tx(3), tx(1)]);
        assert_eq!(asked(&next), [1]);

        assert_eq!(downloads.clear().count(), 3);
        next.get_transactions(&txids).unwrap();
        assert_eq!(asked(&next), [2]);
    }

    #[test]
    fn a_transaction_of_another_txid_is_not_kept() {
        let downloads = LiquidDownloads::default();
        let client = connect(Server { only: Some(tx(1)), ..Default::default() }, &downloads);
        let err = client.get_transactions(&[tx(2).txid()]).unwrap_err();
        assert!(err.to_string().contains("another transaction"), "{err}");
        assert!(downloads.is_empty());
    }

    #[test]
    fn headers_come_500_at_a_time_and_in_the_order_asked() {
        let client = connect(Server::default(), &LiquidDownloads::default());
        let heights: Vec<u32> = (0..1_200).collect();
        let headers = client.get_headers(&heights, &HashMap::new()).unwrap();
        assert!(headers.iter().map(|h| h.height).eq(heights));
        assert_eq!(asked(&client), [500, 500, 200]);
    }

    #[test]
    fn a_closed_connection_asks_nothing_more() {
        let closed = Arc::new(AtomicBool::new(false));
        let mut client = LiquidBatches::new(Server::default(), LiquidDownloads::default(), closed.clone());
        closed.store(true, Ordering::Relaxed);

        assert!(client.tip().is_err());
        assert!(client.broadcast(&tx(1)).is_err());
        assert!(client.get_transactions(&[tx(1).txid()]).is_err());
        assert!(client.get_headers(&[1], &HashMap::new()).is_err());
        assert!(client.get_scripts_history(&[&Script::new()]).is_err());
        assert!(asked(&client).is_empty());
    }
}
