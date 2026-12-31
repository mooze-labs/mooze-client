//! The wollet, with its history at hand.
//!
//! LWK keeps each transaction encrypted in its store, and opens all of them,
//! twice, to list the history. With thousands of transactions that takes
//! about a second, so the history is read once and kept until one of its
//! transactions comes, goes or changes block.

use std::collections::{HashMap, HashSet};
use std::ops::Deref;
use std::sync::OnceLock;

use lwk_wollet::elements::{OutPoint, Script, Transaction, Txid};
use lwk_wollet::{Error, TxDetails, TxOpt, Update, Wollet};

use super::classify::LwkTxView;
use super::to_keychain;
use crate::wallet::explorer::Keychain;

/// A [`Wollet`] to read from. It changes only through the methods here,
/// which know when the history they keep is no longer the wollet's.
pub(super) struct Ledger {
    wollet: Wollet,
    history: OnceLock<History>,
}

/// What the wallet reads from its transactions.
pub(super) struct History {
    /// In the order LWK lists them.
    pub views: Vec<LwkTxView>,
    /// Every output the wallet received, spent or not.
    pub coins: HashSet<OutPoint>,
    /// The scripts of those outputs, with their derivation.
    pub scripts: HashMap<Script, (Keychain, u32)>,
}

impl History {
    fn read(wollet: &Wollet) -> Result<Self, Error> {
        let txs = wollet.transactions()?;
        let received = || txs.iter().flat_map(|t| t.outputs.iter().flatten());
        Ok(Self {
            views: txs.iter().map(LwkTxView::from_wallet_tx).collect(),
            coins: received().map(|o| o.outpoint).collect(),
            scripts: received()
                .map(|o| (o.script_pubkey.clone(), (to_keychain(o.ext_int), o.wildcard_index)))
                .collect(),
        })
    }
}

impl Ledger {
    pub fn new(wollet: Wollet) -> Self {
        Self { wollet, history: OnceLock::new() }
    }

    /// The history of the wollet as it stands.
    pub fn history(&self) -> Result<&History, Error> {
        if let Some(kept) = self.history.get() {
            return Ok(kept);
        }
        let read = History::read(&self.wollet)?;
        Ok(self.history.get_or_init(|| read))
    }

    /// The transaction `txid`, opened alone. [`Wollet::transaction`] opens
    /// the whole history for it.
    pub fn transaction(&self, txid: &Txid) -> Result<Option<TxDetails>, Error> {
        self.wollet.tx_details(txid, &TxOpt::default())
    }

    /// [`Wollet::apply_update`].
    pub fn apply_update(&mut self, update: Update) -> Result<(), Error> {
        // Whatever comes of it: LWK applies an update before it stores it,
        // so one that failed may have changed the history.
        if !self.keeps_history(&update) {
            self.history.take();
        }
        self.wollet.apply_update(update)
    }

    /// [`Wollet::apply_transaction`].
    pub fn apply_transaction(&mut self, tx: Transaction) -> Result<(), Error> {
        self.history.take();
        self.wollet.apply_transaction(tx).map(|_| ())
    }

    /// Whether every transaction stays as it was read. It does when the
    /// update brings only a new tip, as most do, and with it the time of no
    /// block but its own.
    fn keeps_history(&self, update: &Update) -> bool {
        let dates_one = |history: &History| {
            update.timestamps.iter().any(|(height, _)| history.views.iter().any(|v| v.height == Some(*height)))
        };
        update.only_tip() && !self.history.get().is_some_and(dates_one)
    }
}

impl Deref for Ledger {
    type Target = Wollet;

    fn deref(&self) -> &Wollet {
        &self.wollet
    }
}
