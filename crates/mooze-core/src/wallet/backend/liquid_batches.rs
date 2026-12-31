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
//! when the connection goes, so the next scan goes on from there. See
//! [`super::batches`] for Bitcoin.

use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use lwk_wollet::clients::blocking::BlockchainBackend;
use lwk_wollet::elements::{BlockHash, BlockHeader, Script, Transaction, Txid};
use lwk_wollet::{Error, History};

use super::batches::{Downloads, GIVEN_UP, PROOF_BATCH};

type Answer<T> = std::result::Result<T, Error>;

/// The [`Downloads`] of a Liquid wallet.
pub type LiquidDownloads = Downloads<Txid, Transaction>;

/// See the module.
pub(super) struct LiquidBatches<B> {
    server: B,
    downloads: LiquidDownloads,
    closed: Arc<AtomicBool>,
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
        Self { server, downloads, closed }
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
        self.downloads.add(&missing, Transaction::txid, Error::Generic, |batch| {
            self.open()?;
            let txs = self.server.get_transactions(batch)?;
            Ok(txs.into_iter().map(without_surjection_proofs).collect())
        })?;
        txids.iter().map(|txid| self.downloads.get(txid).ok_or(Error::MissingTransaction)).collect()
    }

    fn get_headers(&self, heights: &[u32], hashes: &HashMap<u32, BlockHash>) -> Answer<Vec<BlockHeader>> {
        let mut headers = Vec::with_capacity(heights.len());
        for batch in heights.chunks(PROOF_BATCH) {
            self.open()?;
            headers.extend(self.server.get_headers(batch, hashes)?);
        }
        Ok(headers)
    }

    fn get_scripts_history(&self, scripts: &[&Script]) -> Answer<Vec<Vec<History>>> {
        self.open()?;
        self.server.get_scripts_history(scripts)
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use lwk_wollet::elements::hashes::Hash;
    use lwk_wollet::elements::{BlockExtData, LockTime, OutPoint, TxIn, TxMerkleNode};

    use super::*;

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
    }

    impl BlockchainBackend for Server {
        fn tip(&mut self) -> Answer<BlockHeader> {
            self.asked.borrow_mut().push(1);
            Ok(header(0))
        }

        fn broadcast(&self, tx: &Transaction) -> Answer<Txid> {
            self.asked.borrow_mut().push(1);
            Ok(tx.txid())
        }

        fn get_transactions(&self, txids: &[Txid]) -> Answer<Vec<Transaction>> {
            self.asked.borrow_mut().push(txids.len());
            let known: HashMap<Txid, Transaction> = (0..1_000).map(|seed| (tx(seed).txid(), tx(seed))).collect();
            Ok(txids.iter().map(|txid| self.only.clone().unwrap_or_else(|| known[txid].clone())).collect())
        }

        fn get_headers(&self, heights: &[u32], _: &HashMap<u32, BlockHash>) -> Answer<Vec<BlockHeader>> {
            self.asked.borrow_mut().push(heights.len());
            Ok(heights.iter().map(|h| header(*h)).collect())
        }

        fn get_scripts_history(&self, scripts: &[&Script]) -> Answer<Vec<Vec<History>>> {
            self.asked.borrow_mut().push(scripts.len());
            Ok(vec![vec![]; scripts.len()])
        }
    }

    fn connect(server: Server, downloads: &LiquidDownloads) -> LiquidBatches<Server> {
        LiquidBatches::new(server, downloads.clone(), Arc::default())
    }

    /// What `client` asked of the server since the last time.
    fn asked(client: &LiquidBatches<Server>) -> Vec<usize> {
        client.server.asked.take()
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
