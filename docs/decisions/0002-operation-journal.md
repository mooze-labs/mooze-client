# 0002 · Write-ahead journal of outgoing operations

- **Status:** accepted
- **Date:** 2026-11-22

## Context

BTC sends, Liquid sends, swaps and peg funding turned every timeout or ambiguous error into "failed". Nothing was written before signing or broadcasting, so after a dropped connection or a killed app nobody could tell whether the money left. A "try again" then risked paying twice.

## Decision

1. **One journal in the Rust core** (`mooze-core/src/store/operations.rs`), over the app's `KvStore`. Each record has:
   - the kind (BTC send, Liquid send, asset swap, peg-in, peg-out);
   - the approved summary;
   - the txid, the spent inputs and the signed transaction;
   - the SideSwap quote or peg order;
   - the time of the last broadcast and the syncs since it.
2. **States and the only legal steps between them:**

   ```text
   preparing → signed → submitting → submitted → succeeded
                            ↘ unknown → (submitted | succeeded | not_sent | replaced)
                            ↘ rejected → (succeeded | not_sent | replaced)
   preparing | signed → failed_before_submit
   signed → unknown
   ```

   An illegal step is an error and changes nothing.
3. **Write-ahead.** The record exists before signing. `signed` (txid, inputs, raw transaction) is written before any network call, and `submitting` before the broadcast. When the app opens, a record left `signed` or `submitting` becomes `unknown`, never `failed`.
4. **Gate.** `signed`, `submitting` and `unknown` block every new operation that spends from the same wallet:
   - BTC sends and peg-ins share the Bitcoin wallet;
   - Liquid sends, swaps and peg-outs share the Liquid wallet.

   `rejected` does not block. A node refused that transaction explicitly, so the user may try again, but its inputs stay reserved until the reconciler settles it.
5. **Reconciler** (`mooze-core/src/sync/reconcile.rs`). It moves a record only on proof:
   - **succeeded:** the txid is in the wallet history or any backend knows it.
   - **replaced:** an input was spent by another txid.
   - **not sent:** all of these hold:
     - every input is unspent;
     - two backends answer "no such transaction";
     - two wallet syncs succeeded since the broadcast;
     - 30 minutes passed since the broadcast.

   Only `not_sent` frees the inputs. Anything less leaves the record where it is.
6. **Backends.** The probes are the two public Esplora APIs of the chain:
   - Bitcoin: Blockstream and mempool.space;
   - Liquid: Blockstream and liquid.network.

   They are independent of the Electrum node the wallet syncs with.
7. **Retry.** While a record is unknown, the only retry is rebroadcasting the identical signed transaction: the same txid cannot pay twice. "Already known" settles it as succeeded.
8. **Hosts.**
   - The bridge exposes `ops_list`, `ops_blocking`, `ops_check`, `ops_rebroadcast` and `ops_record_sync`.
   - The mobile app keeps the journal in a keep-alive provider, which checks it every minute while a record is open.
   - The app shows a "don't send it again" notice with "Check status".
   - Review and the slide-to-confirm stay off while the wallet is blocked.

## Consequences

- The wallet send paths (BTC, Liquid), the swap execution and the peg funding must write these steps. Until they do, the journal stays empty and nothing is gated. That work belongs to the tasks of those paths.
- The signed transaction is stored in the app's own data directory. It is not secret, but it is private; it is never sent anywhere except to the network.
- A record never leaves the journal. Pruning old final records can come later.
