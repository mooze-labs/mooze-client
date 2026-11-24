//! Fake chain and HTTP servers on 127.0.0.1 for failure-injection tests.
//!
//! The wallet clients open their own sockets: BDK and LWK talk esplora over
//! reqwest, and Electrum through `electrum-client` over TCP. Their fakes are
//! therefore real servers bound to a free local port, which the wallet
//! reaches through an ordinary URL ([`FakeEsplora::resolver`],
//! [`FakeElectrum::resolver`]).
//!
//! Each server runs one accept thread and one thread per connection, with
//! the standard library only. Dropping a server closes its listener and every
//! open connection, and frees every request held by a hang mode.

mod electrum;
mod esplora;
mod http;

use std::collections::VecDeque;
use std::net::{Shutdown, SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};
use std::time::Duration;

pub use electrum::{FakeElectrum, HeldCall};
pub use esplora::FakeEsplora;
pub use http::{FakeHttpServer, FakeResponse, HttpBehavior, RecordedRequest};

use crate::domain::ChainId;

/// What a fake chain server does with a broadcast.
///
/// [`FakeEsplora`] and [`FakeElectrum`] word the rejections in their own
/// protocol, around the reject reason of bitcoind and elementsd.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Broadcast {
    /// Relays the transaction and answers with its txid.
    Accept,
    /// Refuses the transaction with this node reject reason, for example
    /// `min relay fee not met`.
    Reject(String),
    /// Answers `txn-already-in-mempool`. Some servers answer a rebroadcast of
    /// a transaction they already relayed this way instead of with its txid.
    AlreadyInMempool,
    /// Answers `Transaction already in block chain`.
    AlreadyInChain,
    /// Relays the transaction, then closes the connection without answering:
    /// the client cannot tell whether it went out.
    AcceptThenDrop,
    /// Reads the request and never answers, until the server is dropped or
    /// its hangs are released. The transaction is not relayed.
    Hang,
}

/// Node reject reason of [`Broadcast::AlreadyInMempool`].
pub const ALREADY_IN_MEMPOOL: &str = "txn-already-in-mempool";
/// Node reject reason of [`Broadcast::AlreadyInChain`].
pub const ALREADY_IN_CHAIN: &str = "Transaction already in block chain";
/// Node reject reason when the payload is not a transaction.
pub const TX_DECODE_FAILED: &str = "TX decode failed";

/// A default mode plus modes queued for the next requests, first in first out.
#[derive(Debug, Clone)]
pub(crate) struct Modes<T: Clone> {
    default: T,
    queued: VecDeque<T>,
}

impl<T: Clone> Modes<T> {
    pub(crate) fn new(default: T) -> Self {
        Self { default, queued: VecDeque::new() }
    }

    pub(crate) fn set(&mut self, mode: T) {
        self.default = mode;
    }

    pub(crate) fn queue(&mut self, mode: T) {
        self.queued.push_back(mode);
    }

    pub(crate) fn next(&mut self) -> T {
        self.queued.pop_front().unwrap_or_else(|| self.default.clone())
    }
}

/// Txid of a consensus-encoded transaction of `chain`, or `None` if `raw`
/// does not decode.
pub(crate) fn txid_of(chain: ChainId, raw: &[u8]) -> Option<String> {
    match chain {
        ChainId::Bitcoin => {
            bdk_wallet::bitcoin::consensus::encode::deserialize::<bdk_wallet::bitcoin::Transaction>(raw)
                .ok()
                .map(|tx| tx.compute_txid().to_string())
        }
        ChainId::Liquid => lwk_wollet::elements::encode::deserialize::<lwk_wollet::elements::Transaction>(raw)
            .ok()
            .map(|tx| tx.txid().to_string()),
        ChainId::Lightning | ChainId::Aggregate => None,
    }
}

/// Lower-case hex of `bytes`.
pub(crate) fn to_hex(bytes: &[u8]) -> String {
    use bdk_wallet::bitcoin::hex::DisplayHex;
    bytes.to_lower_hex_string()
}

/// Bytes of a hex string, or `None` if it is not hex.
pub(crate) fn from_hex(s: &str) -> Option<Vec<u8>> {
    use bdk_wallet::bitcoin::hex::FromHex;
    Vec::<u8>::from_hex(s.trim()).ok()
}

/// Released once, then open for good. Requests in a hang mode wait on it.
#[derive(Debug, Default)]
pub(crate) struct Gate {
    released: Mutex<bool>,
    cv: Condvar,
}

impl Gate {
    pub(crate) fn release(&self) {
        *self.released.lock().expect("poisoned") = true;
        self.cv.notify_all();
    }

    pub(crate) fn wait(&self) {
        let mut released = self.released.lock().expect("poisoned");
        while !*released {
            released = self.cv.wait(released).expect("poisoned");
        }
    }
}

type ConnectionHandler = Arc<dyn Fn(TcpStream, &Gate) + Send + Sync>;

/// TCP listener on a free local port that hands each connection to a
/// handler thread.
pub(crate) struct Server {
    addr: SocketAddr,
    stop: Arc<AtomicBool>,
    gate: Arc<Gate>,
    conns: Arc<Mutex<Vec<TcpStream>>>,
    accept: Option<JoinHandle<()>>,
}

impl std::fmt::Debug for Server {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Server").field("addr", &self.addr).finish_non_exhaustive()
    }
}

impl Server {
    /// Binds 127.0.0.1 on a free port and starts accepting.
    ///
    /// `read_timeout` bounds how long a connection thread waits for the
    /// client. `None` waits as long as the client keeps the socket open.
    pub(crate) fn start(read_timeout: Option<Duration>, handler: ConnectionHandler) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind 127.0.0.1");
        let addr = listener.local_addr().expect("local address");
        let stop = Arc::new(AtomicBool::new(false));
        let gate = Arc::new(Gate::default());
        let conns = Arc::new(Mutex::new(Vec::new()));
        let accept = {
            let (stop, gate, conns) = (stop.clone(), gate.clone(), conns.clone());
            thread::spawn(move || {
                for stream in listener.incoming() {
                    if stop.load(Ordering::SeqCst) {
                        break;
                    }
                    let Ok(stream) = stream else { continue };
                    let _ = stream.set_read_timeout(read_timeout);
                    if let Ok(clone) = stream.try_clone() {
                        conns.lock().expect("poisoned").push(clone);
                    }
                    let (handler, gate) = (handler.clone(), gate.clone());
                    thread::spawn(move || handler(stream, &gate));
                }
            })
        };
        Self { addr, stop, gate, conns, accept: Some(accept) }
    }

    pub(crate) fn addr(&self) -> SocketAddr {
        self.addr
    }

    /// Frees every request held by a hang mode, now and later.
    pub(crate) fn release_hangs(&self) {
        self.gate.release();
    }

    /// Closes every connection accepted so far, as a server restart would.
    pub(crate) fn close_connections(&self) {
        for conn in self.conns.lock().expect("poisoned").drain(..) {
            let _ = conn.shutdown(Shutdown::Both);
        }
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        self.gate.release();
        self.close_connections();
        // The accept loop blocks in `accept`: one more connection wakes it up
        // to see the stop flag.
        if TcpStream::connect_timeout(&self.addr, Duration::from_secs(1)).is_ok() {
            if let Some(accept) = self.accept.take() {
                let _ = accept.join();
            }
        }
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;

    /// A one-input, one-output bitcoin transaction that varies with `seed`:
    /// raw bytes and txid.
    pub(crate) fn bitcoin_tx(seed: u8) -> (Vec<u8>, String) {
        use bdk_wallet::bitcoin::hashes::Hash;
        use bdk_wallet::bitcoin::{
            absolute::LockTime, transaction::Version, Amount, OutPoint, ScriptBuf, Sequence, Transaction, TxIn, TxOut,
            Txid, Witness,
        };
        let tx = Transaction {
            version: Version::TWO,
            lock_time: LockTime::ZERO,
            input: vec![TxIn {
                previous_output: OutPoint { txid: Txid::from_byte_array([seed; 32]), vout: 0 },
                script_sig: ScriptBuf::new(),
                sequence: Sequence::MAX,
                witness: Witness::new(),
            }],
            output: vec![TxOut { value: Amount::from_sat(1_000 + u64::from(seed)), script_pubkey: ScriptBuf::new() }],
        };
        (bdk_wallet::bitcoin::consensus::encode::serialize(&tx), tx.compute_txid().to_string())
    }

    /// A one-input, one-output elements transaction that varies with `seed`:
    /// raw bytes and txid.
    pub(crate) fn liquid_tx(seed: u8) -> (Vec<u8>, String) {
        use lwk_wollet::elements::hashes::Hash;
        use lwk_wollet::elements::{confidential, LockTime, OutPoint, Transaction, TxIn, TxOut, Txid};
        let tx = Transaction {
            version: 2,
            lock_time: LockTime::ZERO,
            input: vec![TxIn {
                previous_output: OutPoint::new(Txid::from_byte_array([seed; 32]), 0),
                ..TxIn::default()
            }],
            output: vec![TxOut { value: confidential::Value::Explicit(1_000 + u64::from(seed)), ..TxOut::default() }],
        };
        (lwk_wollet::elements::encode::serialize(&tx), tx.txid().to_string())
    }

    #[test]
    fn queued_modes_go_first_then_the_default() {
        let mut modes = Modes::new(Broadcast::Accept);
        modes.queue(Broadcast::Hang);
        modes.queue(Broadcast::AcceptThenDrop);
        assert_eq!(modes.next(), Broadcast::Hang);
        modes.set(Broadcast::AlreadyInMempool);
        assert_eq!(modes.next(), Broadcast::AcceptThenDrop);
        assert_eq!(modes.next(), Broadcast::AlreadyInMempool);
        assert_eq!(modes.next(), Broadcast::AlreadyInMempool);
    }

    #[test]
    fn txids_decode_per_chain() {
        let (btc, btc_txid) = bitcoin_tx(1);
        let (lq, lq_txid) = liquid_tx(1);
        assert_eq!(txid_of(ChainId::Bitcoin, &btc), Some(btc_txid));
        assert_eq!(txid_of(ChainId::Liquid, &lq), Some(lq_txid));
        assert_eq!(txid_of(ChainId::Bitcoin, b"junk"), None);
        assert_eq!(from_hex(&to_hex(&btc)), Some(btc));
        assert_eq!(from_hex("xyz"), None);
    }
}
