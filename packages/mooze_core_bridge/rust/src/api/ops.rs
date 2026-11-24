//! The journal of outgoing operations: read it, gate new spends on it,
//! and settle unknown outcomes. Thin wrappers over `mooze_app`.

use super::core::{delegate, MoozeCore};
pub use super::types::*;
use crate::ports::on_runtime;

impl MoozeCore {
    /// Every journal record, oldest first.
    pub async fn ops_list(&self) -> Result<Vec<OutgoingOperationDto>, CoreError> {
        delegate!(self.ops_list())
    }

    /// The oldest operation that blocks a new `kind` spend from `wallet`.
    /// While one exists, the host must not start another spend of that
    /// kind from it. Other kinds go on: they never spend its coins.
    pub async fn ops_blocking(
        &self,
        wallet: ChainDto,
        kind: SpendKindDto,
    ) -> Result<Option<OutgoingOperationDto>, CoreError> {
        delegate!(self.ops_blocking(wallet, kind))
    }

    /// How many journal records do not decode. They stop no spend: the
    /// host tells the user and leads to support.
    pub async fn ops_unreadable_count(&self) -> Result<u32, CoreError> {
        delegate!(self.ops_unreadable_count())
    }

    /// Call after each successful sync of `wallet`.
    pub async fn ops_record_sync(&self, wallet: ChainDto) -> Result<(), CoreError> {
        delegate!(self.ops_record_sync(wallet))
    }

    /// Settles the open operations of `wallet` that the evidence proves:
    /// the txid in the wallet or a backend, an input spent elsewhere, or
    /// absence from two backends for 30 minutes after two syncs. Returns
    /// the records that moved.
    pub async fn ops_check(&self, wallet: ChainDto) -> Result<Vec<OutgoingOperationDto>, CoreError> {
        delegate!(self.ops_check(wallet))
    }

    /// Sends the identical signed transaction of an unknown operation
    /// again. The only retry while the outcome is unknown.
    pub async fn ops_rebroadcast(&self, local_id: String) -> Result<OutgoingOperationDto, CoreError> {
        delegate!(self.ops_rebroadcast(local_id))
    }
}
