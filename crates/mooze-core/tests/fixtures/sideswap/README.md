# Recorded SideSwap sessions

Each `<name>.jsonl` file is the transcript of one real SideSwap session, one
frame per line:

```json
{"dir":"sent","frame":{"id":3,"method":"market","params":{"get_quote":{"quote_id":42}}}}
{"dir":"received","frame":{"id":3,"method":"market","result":{"get_quote":{"pset":"cHNldP8B...","ttl":30000}}}}
```

Tests check the swap PSET against these files: the quote the app accepted
and the PSET the server sent for it. A synthetic exchange cannot stand in
for them.

## Loading one in a test

```rust
use mooze_core::testing::sideswap::{FakeSideSwap, Transcript};

let fixture = Transcript::load_fixture("lbtc_usdt_testnet")?.swap_fixture().expect("a swap");
// fixture.start_quotes, fixture.quote, fixture.pset, fixture.signed_pset, fixture.txid
let server = FakeSideSwap::replaying(&fixture); // same market, quote and PSET
```

## Recording one

1. Use a testnet wallet with a little testnet L-BTC. The transcript keeps
   addresses, UTXOs and PSETs, and it is committed to the repository: never
   record a wallet that holds real funds.
2. In a testnet build, wrap the WebSocket connector of the SideSwap client:
   `RecordingWs::new(TungsteniteConnector)` (enable the `test-harness`
   feature of `mooze-core` for that build only).
3. Do one small swap, for example L-BTC to USDt, through to the txid.
4. Write `recorder.transcript().to_json_lines()` to
   `tests/fixtures/sideswap/<pair>_<network>.jsonl`.

The recorder replaces the `api_key` of `login_client` and the session
`cookie` of its answer with `<redacted>`. Check the file before you commit
it.

## Sessions

Recorded on 2026-11-23 on the Liquid testnet
(`wss://api-testnet.sideswap.io/json-rpc-ws`), through the app's own path:
the core's Liquid wallet, the PSET check of `sideswap::verify` and the
journal. The L-BTC/USDt testnet market takes its fee in L-BTC
(`fee_asset: Base`).

| File | Swap | Quote | Wallet change on chain | Txid |
|---|---|---|---|---|
| `lbtc_usdt_testnet.jsonl` | 20 000 sats of L-BTC for USDt (`asset_type: Base`) | base 19 880, quote 1 199 948 966, fees 40 + 80 | L-BTC −20 000, USDt +1 199 948 966 | `56022cc8…2ab1` |
| `usdt_lbtc_testnet.jsonl` | 5 USDt for L-BTC (`asset_type: Quote`) | base 7 974, quote 500 000 000, fees 16 + 80 | USDt −500 000 000, L-BTC +7 878 | `fe1a6ffb…cbd7` |

In both, the wallet paid no network fee beyond the quote. The tests are in
`src/sideswap/recorded.rs`.
