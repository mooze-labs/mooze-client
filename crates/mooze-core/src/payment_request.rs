//! Exact payment requests for asset-aware hosts; no floating point amounts.
#[cfg(test)]
mod tests {
    use super::*;
    const BTC: &str = "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx";
    #[test]
    fn amounts_are_exact_and_ambiguous_queries_rejected() {
        assert_eq!(parse_units("0.00000001").unwrap(), 1);
        assert_eq!(parse_units("90071992.54740993").unwrap(), 9_007_199_254_740_993);
        for bad in ["1e2", "-1", "0", "0.000000001", "18446744073709551616"] {
            assert!(parse_units(bad).is_err());
        }
        assert!(parse(&format!("bitcoin:{BTC}?amount=1&amount=2"), AppNetwork::Testnet).is_err());
        assert!(parse(&format!("bitcoin:{BTC}?req-unknown=1"), AppNetwork::Testnet).is_err());
        assert!(parse(&format!("liquidnetwork:{BTC}"), AppNetwork::Testnet).is_err());
    }
    #[test]
    fn description_roundtrip_and_wrong_network() {
        let req = ExactPaymentRequest {
            chain: ChainId::Bitcoin,
            address: BTC.into(),
            asset_id: None,
            amount_units: Some(1),
            description: Some("Café & pão + café".into()),
        };
        assert_eq!(parse(&encode(&req).unwrap(), AppNetwork::Testnet).unwrap(), req);
        assert!(parse(&encode(&req).unwrap(), AppNetwork::Mainnet).is_err());
    }

    const BC1: &str = "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh";
    const USDT: &str = "ce091c998b83c78bb71a632313ba3760f1763d9cfcffae02258ffa9865a37bd2";

    /// Liquid addresses built from the secp256k1 generator point.
    fn liquid(params: &'static AddressParams, confidential: bool, nested: bool) -> String {
        use lwk_wollet::elements::bitcoin::{secp256k1, PublicKey};
        let g = "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798";
        let pk = PublicKey::from_str(g).unwrap();
        let blinder = confidential.then(|| secp256k1::PublicKey::from_str(g).unwrap());
        let a = if nested {
            elements::Address::p2shwpkh(&pk, blinder, params)
        } else {
            elements::Address::p2wpkh(&pk, blinder, params)
        };
        a.to_string()
    }

    #[test]
    fn bitcoin_addresses_are_parsed_not_guessed() {
        let m = AppNetwork::Mainnet;
        for a in [
            BC1,
            "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa",
            "32iVBEu4dxkUQk9dJbZUiBiQdmypcEyJRf",
            "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0",
        ] {
            let r = parse(a, m).unwrap_or_else(|e| panic!("{a}: {e}"));
            assert_eq!((r.chain, r.address.as_str()), (ChainId::Bitcoin, a));
        }
        let r = parse(&format!("BITCOIN:{BC1}?AMOUNT=0.001&Label=Shop"), m).unwrap();
        assert_eq!((r.amount_units, r.address.as_str()), (Some(100_000), BC1));
        assert!(parse(BTC, m).is_err());
        assert_eq!(parse(BTC, AppNetwork::Testnet).unwrap().chain, ChainId::Bitcoin);
        assert!(parse("bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlj", m).is_err()); // bad checksum
        assert!(parse("mooze", m).is_err());
        assert!(parse(&format!("bitcoin:{BC1}?assetid={USDT}"), m).is_err());
    }

    #[test]
    fn liquid_addresses_must_be_confidential_and_of_the_network() {
        let m = AppNetwork::Mainnet;
        let conf = liquid(&AddressParams::LIQUID, true, false);
        let nested = liquid(&AddressParams::LIQUID, true, true);
        assert!(conf.starts_with("lq1") && nested.starts_with("VJL"));
        for a in [&conf, &nested] {
            assert_eq!(parse(a, m).unwrap().chain, ChainId::Liquid, "{a}");
        }
        let r = parse(&format!("liquidnetwork:{conf}?amount=12.5&assetid={USDT}"), m).unwrap();
        assert_eq!((r.asset_id.as_deref(), r.amount_units), (Some(USDT), Some(1_250_000_000)));
        // The wallet blinds every Liquid output: an unconfidential address cannot be paid.
        for unconf in [liquid(&AddressParams::LIQUID, false, false), liquid(&AddressParams::LIQUID, false, true)] {
            assert!(parse(&unconf, m).is_err(), "{unconf}");
        }
        let testnet = liquid(&AddressParams::LIQUID_TESTNET, true, false);
        assert!(testnet.starts_with("tlq1"));
        assert!(parse(&testnet, m).is_err());
        assert_eq!(parse(&testnet, AppNetwork::Testnet).unwrap().chain, ChainId::Liquid);
        assert!(parse(&conf, AppNetwork::Testnet).is_err());
        let regtest = liquid(&AddressParams::ELEMENTS, true, false);
        assert_eq!(parse(&regtest, AppNetwork::Regtest).unwrap().chain, ChainId::Liquid);
        assert!(parse("VJLCzH7NXR4xbD5jMqZmLz8yGxE6SqYk3P", m).is_err()); // prefix only, not an address
        assert!(parse(&format!("liquidnetwork:{BC1}"), m).is_err());
        assert!(parse(&format!("bitcoin:{conf}"), m).is_err());
    }

    // A peg checks its addresses with the same parsing: the chain asked
    // for, on the app's network, in one text per address.
    #[test]
    fn canonical_address_is_of_the_chain_and_the_network() {
        let m = AppNetwork::Mainnet;
        assert_eq!(canonical_address(BC1, ChainId::Bitcoin, m).as_deref(), Some(BC1));
        assert_eq!(canonical_address(&BC1.to_uppercase(), ChainId::Bitcoin, m).as_deref(), Some(BC1));
        assert_eq!(canonical_address(BTC, ChainId::Bitcoin, AppNetwork::Testnet).as_deref(), Some(BTC));
        assert_eq!(canonical_address(BTC, ChainId::Bitcoin, m), None);
        assert_eq!(canonical_address(BC1, ChainId::Liquid, m), None);
        assert_eq!(canonical_address(BC1, ChainId::Lightning, m), None);
        let conf = liquid(&AddressParams::LIQUID, true, false);
        assert_eq!(canonical_address(&conf, ChainId::Liquid, m), Some(conf.clone()));
        assert_eq!(canonical_address(&conf, ChainId::Bitcoin, m), None);
        assert_eq!(canonical_address(&conf, ChainId::Liquid, AppNetwork::Testnet), None);
        assert_eq!(canonical_address(&liquid(&AddressParams::LIQUID, false, false), ChainId::Liquid, m), None);
        assert_eq!(canonical_address("bc1ext", ChainId::Bitcoin, m), None);
    }

    #[test]
    fn lightning_is_refused_in_every_form() {
        for input in [
            "lnbc10u1p0xlkhkpp5test",
            "LNBC10U1P0XLKHKPP5TEST",
            "lntb10u1p0xlkhkpp5test",
            "lightning:lnbc10u1p0xlkhkpp5test",
            "LIGHTNING:LNBC10U1P0XLKHKPP5TEST",
            "LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2",
            "lnurlp://example.com/lnurlp/satoshi",
            "lno1qcp4256ypqpq86q2pucnq42ngssx2an9wfujqerp0y2pqun4wd68jtn00fkxzcnn9",
            "satoshi@walletofsatoshi.com",
            "₿satoshi@example.com",
            "bitcoin:lnbc10u1p0xlkhkpp5test",
            "bitcoin:?lightning=lnbc10u1p0xlkhkpp5test",
        ] {
            let error = parse(input, AppNetwork::Mainnet).unwrap_err();
            assert!(input.starts_with("bitcoin:?") || error.to_string().contains("lightning"), "{input}: {error}");
        }
        assert!(is_lightning("ana@exemplo.com.br"));
        assert!(!is_lightning(&format!("bitcoin:{BC1}?label=ana@exemplo.com.br")));
        assert!(!is_lightning("a@b"));
        let r = parse(&format!("bitcoin:{BC1}?amount=0.001&lightning=lnbc10u1p0xlkhk"), AppNetwork::Mainnet).unwrap();
        assert_eq!((r.chain, r.amount_units), (ChainId::Bitcoin, Some(100_000)));
    }

    #[test]
    fn required_parameters_are_refused_in_any_case() {
        for query in ["req-foo=1", "REQ-FOO=1", "Req-Foo=", "amount=1&req-x=y"] {
            assert!(parse(&format!("bitcoin:{BC1}?{query}"), AppNetwork::Mainnet).is_err(), "{query}");
        }
        assert!(parse(&format!("bitcoin:{BC1}?foo=1&request=2"), AppNetwork::Mainnet).is_ok());
    }

    /// The refusals of the mobile parser, from the vector file both apps
    /// share, hold here too. Not an unsupported asset: the desktop session
    /// approves assets, the parser reads any asset ID.
    #[test]
    fn shared_vectors_the_mobile_parser_refuses_are_refused() {
        let file: serde_json::Value =
            serde_json::from_str(include_str!("../../../apps/mobile/test/fixtures/payment_uri_vectors.json")).unwrap();
        let mut checked = 0;
        for vector in file["vectors"].as_array().unwrap() {
            if vector["valid"].as_bool() != Some(false) || vector["error"] == "unsupportedAsset" {
                continue;
            }
            let input = vector["input"].as_str().unwrap();
            assert!(parse(input, AppNetwork::Mainnet).is_err(), "{}: {input}", vector["name"]);
            checked += 1;
        }
        assert!(checked > 20, "{checked}");
    }
}
use std::str::FromStr;

use bdk_wallet::bitcoin::{self, address::NetworkUnchecked};
use lwk_wollet::elements::{self, AddressParams};

use crate::{
    domain::{AppNetwork, ChainId},
    Error, Result,
};
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExactPaymentRequest {
    pub chain: ChainId,
    pub address: String,
    pub asset_id: Option<String>,
    pub amount_units: Option<u64>,
    pub description: Option<String>,
}
pub fn parse_units(value: &str) -> Result<u64> {
    let (whole, fraction) = value.split_once('.').unwrap_or((value, ""));
    if whole.is_empty()
        || !whole.bytes().all(|b| b.is_ascii_digit())
        || fraction.len() > 8
        || !fraction.bytes().all(|b| b.is_ascii_digit())
        || value.ends_with('.')
    {
        return Err(Error::invalid("invalid decimal amount"));
    }
    let whole = whole.parse::<u64>().map_err(|_| Error::invalid("amount overflow"))?;
    let frac =
        if fraction.is_empty() { 0 } else { fraction.parse::<u64>().map_err(|_| Error::invalid("invalid amount"))? };
    whole
        .checked_mul(100_000_000)
        .and_then(|w| w.checked_add(frac * 10u64.pow(8 - fraction.len() as u32)))
        .filter(|v| *v > 0)
        .ok_or_else(|| Error::invalid("amount overflow or zero"))
}
fn decode(value: &str) -> Result<String> {
    let mut bytes = Vec::new();
    let mut input = value.bytes();
    while let Some(b) = input.next() {
        if b == b'%' {
            let a = input.next().and_then(|v| (v as char).to_digit(16));
            let c = input.next().and_then(|v| (v as char).to_digit(16));
            match (a, c) {
                (Some(a), Some(c)) => bytes.push((a * 16 + c) as u8),
                _ => return Err(Error::invalid("invalid URI escape")),
            }
        } else {
            bytes.push(b)
        }
    }
    String::from_utf8(bytes).map_err(|_| Error::invalid("invalid URI text"))
}
fn escape(value: &str) -> String {
    value
        .bytes()
        .map(|b| {
            if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
                (b as char).to_string()
            } else {
                format!("%{b:02X}")
            }
        })
        .collect()
}
/// Starts of Lightning inputs: a `lightning:` link, LNURL (bech32, LUD-17
/// schemes, LNURL-auth), BOLT11 invoices of every network, BOLT12 offers,
/// invoices and invoice requests.
const LIGHTNING_PREFIXES: [&str; 9] =
    ["lightning:", "lnurl", "keyauth:", "lnbc", "lntb", "lnsb", "lno1", "lni1", "lnr1"];

/// True for Lightning in any form, including a Lightning address
/// (`user@domain`, BIP353's `₿user@domain`). The wallet pays on-chain only.
fn is_lightning(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    if LIGHTNING_PREFIXES.iter().any(|p| lower.starts_with(p)) {
        return true;
    }
    let text = text.strip_prefix('₿').unwrap_or(text);
    let Some((user, domain)) = text.split_once('@') else { return false };
    let plain = |s: &str| !s.is_empty() && !s.chars().any(|c| c.is_whitespace() || "@?&=:/".contains(c));
    plain(user) && plain(domain) && domain.char_indices().any(|(i, c)| c == '.' && i > 0 && i + 1 < domain.len())
}

fn bitcoin_network(n: AppNetwork) -> bitcoin::Network {
    match n {
        AppNetwork::Mainnet => bitcoin::Network::Bitcoin,
        AppNetwork::Testnet => bitcoin::Network::Testnet,
        AppNetwork::Regtest => bitcoin::Network::Regtest,
    }
}

/// The Liquid address parameters of `n`.
pub(crate) fn liquid_params(n: AppNetwork) -> &'static AddressParams {
    match n {
        AppNetwork::Mainnet => &AddressParams::LIQUID,
        AppNetwork::Testnet => &AddressParams::LIQUID_TESTNET,
        AppNetwork::Regtest => &AddressParams::ELEMENTS,
    }
}

fn is_bitcoin_address(address: &str, n: AppNetwork) -> bool {
    canonical_address(address, ChainId::Bitcoin, n).is_some()
}

/// A confidential Liquid address of the network. The wallet blinds every
/// output, so the core refuses an unconfidential one.
fn is_liquid_address(address: &str, n: AppNetwork) -> bool {
    canonical_address(address, ChainId::Liquid, n).is_some()
}

/// `address` in its canonical text, when it is an address of `chain` on
/// `network` that the wallet can pay: a Bitcoin address, or a confidential
/// Liquid one. `None` for anything else, an address of another network
/// included. Two spellings of one address (bech32 in capitals) give the
/// same text.
pub fn canonical_address(address: &str, chain: ChainId, network: AppNetwork) -> Option<String> {
    match chain {
        ChainId::Bitcoin => bitcoin::Address::<NetworkUnchecked>::from_str(address)
            .ok()
            .and_then(|a| a.require_network(bitcoin_network(network)).ok())
            .map(|a| a.to_string()),
        ChainId::Liquid => elements::Address::from_str(address)
            .ok()
            .filter(|a| a.params == liquid_params(network) && a.blinding_pubkey.is_some())
            .map(|a| a.to_string()),
        ChainId::Lightning | ChainId::Aggregate => None,
    }
}

/// Reads a payment request strictly: a real address of `network` (Bitcoin,
/// or confidential Liquid), never a prefix guess; Lightning refused; an
/// unknown `req-` parameter refused (BIP21); exact amounts.
pub fn parse(input: &str, network: AppNetwork) -> Result<ExactPaymentRequest> {
    let raw = input.trim();
    if raw.len() > 8192 || raw.contains('#') {
        return Err(Error::invalid("invalid payment request"));
    }
    let (path, query) = raw.split_once('?').unwrap_or((raw, ""));
    let (scheme, address) = match path.split_once(':') {
        Some((s, a)) => (Some(s.to_ascii_lowercase()), a),
        None => (None, path),
    };
    let address = address.trim();
    if is_lightning(raw) || is_lightning(address) {
        return Err(Error::invalid("lightning destinations are not supported"));
    }
    let chain = if is_bitcoin_address(address, network) {
        ChainId::Bitcoin
    } else if is_liquid_address(address, network) {
        ChainId::Liquid
    } else {
        return Err(Error::invalid(format!("invalid address for {network:?}")));
    };
    if let Some(s) = scheme {
        if !matches!(
            (s.as_str(), chain),
            ("bitcoin", ChainId::Bitcoin) | ("liquidnetwork", ChainId::Liquid) | ("liquid", ChainId::Liquid)
        ) {
            return Err(Error::invalid("payment network mismatch"));
        }
    }
    let mut result = ExactPaymentRequest {
        chain,
        address: address.to_owned(),
        asset_id: None,
        amount_units: None,
        description: None,
    };
    let mut seen = std::collections::BTreeSet::new();
    for parameter in query.split('&').filter(|p| !p.is_empty()) {
        let (key, value) = parameter.split_once('=').ok_or_else(|| Error::invalid("invalid URI parameter"))?;
        // Keys are case-insensitive (BIP21): `REQ-X` is as required as `req-x`.
        let key = decode(key)?.to_lowercase();
        let value = decode(value)?;
        if !seen.insert(key.clone()) {
            return Err(Error::invalid("duplicate URI parameter"));
        }
        match key.as_str() {
            "amount" => result.amount_units = Some(parse_units(&value)?),
            "assetid" => {
                if chain != ChainId::Liquid || value.len() != 64 || !value.bytes().all(|b| b.is_ascii_hexdigit()) {
                    return Err(Error::invalid("invalid asset ID"));
                }
                result.asset_id = Some(value.to_ascii_lowercase());
            }
            "message" => result.description = Some(value),
            "label" => {}
            key if key.starts_with("req-") => return Err(Error::invalid("unsupported required URI parameter")),
            _ => {}
        }
    }
    Ok(result)
}
pub fn encode(request: &ExactPaymentRequest) -> Result<String> {
    let scheme = match request.chain {
        ChainId::Bitcoin => "bitcoin",
        ChainId::Liquid => "liquidnetwork",
        _ => return Err(Error::invalid("unsupported network")),
    };
    let mut params = Vec::new();
    if let Some(id) = &request.asset_id {
        params.push(format!("assetid={}", escape(id)));
    }
    if let Some(amount) = request.amount_units {
        if amount == 0 {
            return Err(Error::invalid("amount must be positive"));
        }
        params.push(format!("amount={}.{:08}", amount / 100_000_000, amount % 100_000_000));
    }
    if let Some(description) = &request.description {
        if !description.is_empty() {
            params.push(format!("message={}", escape(description)));
        }
    }
    Ok(format!(
        "{scheme}:{}{}",
        request.address,
        if params.is_empty() { String::new() } else { format!("?{}", params.join("&")) }
    ))
}
