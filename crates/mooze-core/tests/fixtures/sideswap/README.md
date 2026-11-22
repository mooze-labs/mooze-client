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

The recorder replaces the `api_key` of `login_client` with `<redacted>`.
Check the file before you commit it.

## Status

No session is recorded yet.
