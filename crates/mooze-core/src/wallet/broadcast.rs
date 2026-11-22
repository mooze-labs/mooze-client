//! What a failed broadcast means for the money.
//!
//! Shared by the Bitcoin and Liquid wallets: an answer that the
//! transaction is already there is a success, an explicit refusal of the
//! node is a rejection, and anything else may have reached the network.

/// Why a broadcast did not go through.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BroadcastFailure {
    /// The node refused this transaction explicitly; it is not on the
    /// network through this node.
    Rejected(String),
    /// A transport error, a timeout, or an answer that proves nothing: the
    /// transaction may have reached the network.
    Unknown(String),
}

/// Node answers meaning the transaction is already in its mempool or chain.
const ALREADY_KNOWN: [&str; 5] = [
    "already in block chain",
    "already in mempool",
    "txn-already-known",
    "txn-already-in-mempool",
    "transaction already exists",
];

/// Answers that look like a refusal but may come from this very
/// transaction, already confirmed: its inputs are gone because it spent
/// them. The reconciler decides those.
const MAYBE_OURS: [&str; 3] = ["missingorspent", "missing-inputs", "missing inputs"];

/// The outcome of a broadcast error `text`, where `refused` says whether
/// the node answered (rather than the transport failing):
///
/// | Answer | Outcome |
/// |---|---|
/// | already in the mempool or chain | accepted |
/// | inputs missing or spent | unknown |
/// | any other answer of the node | rejected |
/// | transport error or timeout | unknown |
pub fn classify_broadcast(text: &str, refused: bool) -> std::result::Result<(), BroadcastFailure> {
    let lower = text.to_lowercase();
    if ALREADY_KNOWN.iter().any(|m| lower.contains(m)) {
        return Ok(());
    }
    if refused && !MAYBE_OURS.iter().any(|m| lower.contains(m)) {
        return Err(BroadcastFailure::Rejected(text.to_owned()));
    }
    Err(BroadcastFailure::Unknown(text.to_owned()))
}

/// Whether an Electrum error carries a refusal of the server rather than a
/// transport failure.
#[cfg(all(feature = "electrum", not(target_arch = "wasm32")))]
pub fn electrum_refusal(text: &str) -> bool {
    let lower = text.to_lowercase();
    [
        "electrum server error",
        "rpc error",
        "rejected",
        "bad-txns",
        "min relay fee",
        "insufficient fee",
        "dust",
        "mandatory-script-verify",
    ]
    .iter()
    .any(|m| lower.contains(m))
}

/// Whether an LWK Esplora error carries an answer of the node: LWK reads
/// the body of a refused broadcast as a txid and fails to parse it.
pub fn lwk_esplora_refusal(text: &str) -> bool {
    text.contains("Failed to parse response to txid")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn broadcast_errors_map_to_outcomes() {
        assert_eq!(classify_broadcast("sendrawtransaction RPC error: txn-already-in-mempool", true), Ok(()));
        assert_eq!(classify_broadcast("Transaction already in block chain", true), Ok(()));
        assert!(matches!(classify_broadcast("min relay fee not met", true), Err(BroadcastFailure::Rejected(_))));
        // Its own inputs may be gone because it already confirmed.
        assert!(matches!(
            classify_broadcast("bad-txns-inputs-missingorspent", true),
            Err(BroadcastFailure::Unknown(_))
        ));
        assert!(matches!(classify_broadcast("connection reset by peer", false), Err(BroadcastFailure::Unknown(_))));
    }

    #[test]
    fn an_lwk_esplora_refusal_is_the_node_answering() {
        let text = "Failed to parse response to txid. Response: sendrawtransaction RPC error: bad-txns-in-belowout";
        assert!(lwk_esplora_refusal(text));
        assert!(matches!(classify_broadcast(text, lwk_esplora_refusal(text)), Err(BroadcastFailure::Rejected(_))));
        assert!(!lwk_esplora_refusal("error sending request for url"));
    }
}
