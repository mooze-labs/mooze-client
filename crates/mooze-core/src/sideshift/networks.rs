//! Stablecoins and networks reachable through SideShift, the routes the app
//! offers, and a format check of the addresses a user pastes for them.
//!
//! The wallet only holds USDT on Liquid. Every route pairs USDT-Liquid with
//! a stablecoin on another network: sending USDC converts USDT-Liquid into
//! USDC there, and USDC received arrives as USDT-Liquid.
//!
//! The address check only stops an address of the wrong kind before a quote
//! is asked. The backend validates every client address again, and the app
//! verifies what the backend returns (see [`super::rules`]).
//!
//! Coin and network ids come from SideShift `GET /v2/coins` (checked on
//! 2026-12-05): USDT on `ton`, `optimism`, `liquid`, `tron`, `avax`,
//! `ethereum`, `aptos`, `bsc` and `solana`, with Polygon and Arbitrum USDT
//! listed as the coin `USDT0` (same token contracts); USDC on `base`,
//! `ethereum`, `solana`, `polygon`, `arbitrum`, `optimism`, `avax`, `bsc`
//! and `stellar`, among others, and not on Liquid. `networksWithMemo`: USDT
//! `ton`; USDC `stellar` and `algorand`.

use bdk_wallet::bitcoin::base58;
use bdk_wallet::bitcoin::base64::engine::general_purpose::{STANDARD, URL_SAFE};
use bdk_wallet::bitcoin::base64::Engine;
use serde::{Deserialize, Serialize};

/// SideShift ticker of Tether USD.
pub const USDT_COIN: &str = "USDT";
/// SideShift ticker of USDT on Polygon and Arbitrum.
pub const USDT0_COIN: &str = "USDT0";
/// SideShift ticker of USD Coin.
pub const USDC_COIN: &str = "USDC";

/// A network on which SideShift moves a stablecoin to or from Liquid.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StableNetwork {
    Liquid,
    Ethereum,
    Tron,
    Bsc,
    Solana,
    Polygon,
    Arbitrum,
    Optimism,
    Avalanche,
    Ton,
    Base,
    Stellar,
}

/// A stablecoin on the other side of a transfer.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StableCoin {
    /// Tether USD. Also the coin of records written before USDC existed.
    #[default]
    Usdt,
    /// USD Coin.
    Usdc,
}

/// The family an address belongs to. Every EVM network shares one format.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AddressFamily {
    Liquid,
    Evm,
    Tron,
    Solana,
    Ton,
    Stellar,
}

impl StableNetwork {
    /// Every network, Liquid first.
    pub const ALL: [StableNetwork; 12] = [
        StableNetwork::Liquid,
        StableNetwork::Ethereum,
        StableNetwork::Tron,
        StableNetwork::Bsc,
        StableNetwork::Solana,
        StableNetwork::Polygon,
        StableNetwork::Arbitrum,
        StableNetwork::Optimism,
        StableNetwork::Avalanche,
        StableNetwork::Ton,
        StableNetwork::Base,
        StableNetwork::Stellar,
    ];

    /// The networks on the other side of a transfer.
    pub const EXTERNAL: [StableNetwork; 11] = [
        StableNetwork::Ethereum,
        StableNetwork::Tron,
        StableNetwork::Bsc,
        StableNetwork::Solana,
        StableNetwork::Polygon,
        StableNetwork::Arbitrum,
        StableNetwork::Optimism,
        StableNetwork::Avalanche,
        StableNetwork::Ton,
        StableNetwork::Base,
        StableNetwork::Stellar,
    ];

    /// SideShift network id.
    pub fn sideshift_id(self) -> &'static str {
        match self {
            StableNetwork::Liquid => "liquid",
            StableNetwork::Ethereum => "ethereum",
            StableNetwork::Tron => "tron",
            StableNetwork::Bsc => "bsc",
            StableNetwork::Solana => "solana",
            StableNetwork::Polygon => "polygon",
            StableNetwork::Arbitrum => "arbitrum",
            StableNetwork::Optimism => "optimism",
            StableNetwork::Avalanche => "avax",
            StableNetwork::Ton => "ton",
            StableNetwork::Base => "base",
            StableNetwork::Stellar => "stellar",
        }
    }

    /// Name shown to the user.
    pub fn display_name(self) -> &'static str {
        match self {
            StableNetwork::Liquid => "Liquid",
            StableNetwork::Ethereum => "Ethereum",
            StableNetwork::Tron => "TRON",
            StableNetwork::Bsc => "BNB",
            StableNetwork::Solana => "Solana",
            StableNetwork::Polygon => "Polygon",
            StableNetwork::Arbitrum => "Arbitrum",
            StableNetwork::Optimism => "Optimism",
            StableNetwork::Avalanche => "Avalanche",
            StableNetwork::Ton => "TON",
            StableNetwork::Base => "Base",
            StableNetwork::Stellar => "Stellar",
        }
    }

    /// Token standard that cards and exchanges print next to the network.
    /// The rollups, Avalanche and Stellar have no name in common use.
    pub fn token_standard(self) -> Option<&'static str> {
        match self {
            StableNetwork::Ethereum => Some("ERC-20"),
            StableNetwork::Tron => Some("TRC-20"),
            StableNetwork::Bsc => Some("BEP-20"),
            StableNetwork::Solana => Some("SPL"),
            StableNetwork::Ton => Some("Jetton"),
            _ => None,
        }
    }

    /// True when a transfer on this network needs a memo (SideShift
    /// `networksWithMemo`).
    pub fn needs_memo(self) -> bool {
        matches!(self, StableNetwork::Ton | StableNetwork::Stellar)
    }

    /// Address family of the network.
    pub fn family(self) -> AddressFamily {
        match self {
            StableNetwork::Liquid => AddressFamily::Liquid,
            StableNetwork::Tron => AddressFamily::Tron,
            StableNetwork::Solana => AddressFamily::Solana,
            StableNetwork::Ton => AddressFamily::Ton,
            StableNetwork::Stellar => AddressFamily::Stellar,
            StableNetwork::Ethereum
            | StableNetwork::Bsc
            | StableNetwork::Polygon
            | StableNetwork::Arbitrum
            | StableNetwork::Optimism
            | StableNetwork::Avalanche
            | StableNetwork::Base => AddressFamily::Evm,
        }
    }

    /// True for Liquid.
    pub fn is_liquid(self) -> bool {
        self == StableNetwork::Liquid
    }
}

impl StableCoin {
    /// Every coin.
    pub const ALL: [StableCoin; 2] = [StableCoin::Usdt, StableCoin::Usdc];

    /// Ticker shown to the user.
    pub fn ticker(self) -> &'static str {
        match self {
            StableCoin::Usdt => USDT_COIN,
            StableCoin::Usdc => USDC_COIN,
        }
    }
}

/// A stablecoin on one network: one side of a transfer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct StableAsset {
    pub coin: StableCoin,
    pub network: StableNetwork,
}

/// USDT on Liquid: the side of every transfer that is the wallet.
pub const USDT_LIQUID: StableAsset = StableAsset::usdt(StableNetwork::Liquid);

/// The routes the app offers, in display order: USDT, then USDC. Each pairs
/// the asset with [`USDT_LIQUID`], both ways.
pub const ROUTES: [StableAsset; 18] = [
    StableAsset::usdt(StableNetwork::Tron),
    StableAsset::usdt(StableNetwork::Solana),
    StableAsset::usdt(StableNetwork::Ethereum),
    StableAsset::usdt(StableNetwork::Bsc),
    StableAsset::usdt(StableNetwork::Polygon),
    StableAsset::usdt(StableNetwork::Arbitrum),
    StableAsset::usdt(StableNetwork::Optimism),
    StableAsset::usdt(StableNetwork::Avalanche),
    StableAsset::usdt(StableNetwork::Ton),
    StableAsset::usdc(StableNetwork::Base),
    StableAsset::usdc(StableNetwork::Ethereum),
    StableAsset::usdc(StableNetwork::Solana),
    StableAsset::usdc(StableNetwork::Polygon),
    StableAsset::usdc(StableNetwork::Arbitrum),
    StableAsset::usdc(StableNetwork::Optimism),
    StableAsset::usdc(StableNetwork::Avalanche),
    StableAsset::usdc(StableNetwork::Bsc),
    StableAsset::usdc(StableNetwork::Stellar),
];

impl StableAsset {
    pub const fn new(coin: StableCoin, network: StableNetwork) -> Self {
        Self { coin, network }
    }

    /// USDT on `network`.
    pub const fn usdt(network: StableNetwork) -> Self {
        Self::new(StableCoin::Usdt, network)
    }

    /// USDC on `network`.
    pub const fn usdc(network: StableNetwork) -> Self {
        Self::new(StableCoin::Usdc, network)
    }

    /// SideShift ticker of the coin on this network: USDT is `USDT0` on
    /// Polygon and Arbitrum.
    pub fn sideshift_coin(self) -> &'static str {
        match (self.coin, self.network) {
            (StableCoin::Usdt, StableNetwork::Polygon | StableNetwork::Arbitrum) => USDT0_COIN,
            (StableCoin::Usdt, _) => USDT_COIN,
            (StableCoin::Usdc, _) => USDC_COIN,
        }
    }

    /// `coin-network` id of the backend pair route, for example `usdt-tron`
    /// or `usdc-base`.
    pub fn pair_id(self) -> String {
        format!("{}-{}", self.sideshift_coin().to_ascii_lowercase(), self.network.sideshift_id())
    }

    /// The asset of a SideShift coin and network pair, if it is
    /// [`USDT_LIQUID`] or one of the [`ROUTES`]. Ids compare without case.
    pub fn from_sideshift(coin: &str, network: &str) -> Option<Self> {
        let (coin, network) = (coin.trim(), network.trim());
        std::iter::once(USDT_LIQUID).chain(ROUTES).find(|a| {
            a.network.sideshift_id().eq_ignore_ascii_case(network) && a.sideshift_coin().eq_ignore_ascii_case(coin)
        })
    }

    /// True for an asset on Liquid.
    pub fn is_liquid(self) -> bool {
        self.network.is_liquid()
    }

    /// True when a transfer of this asset needs a memo.
    pub fn needs_memo(self) -> bool {
        self.network.needs_memo()
    }

    /// Token standard printed next to the network, the same for every coin
    /// on it.
    pub fn token_standard(self) -> Option<&'static str> {
        self.network.token_standard()
    }
}

/// Why a pasted address cannot be used on a network.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, thiserror::Error)]
#[serde(rename_all = "snake_case")]
pub enum AddressIssue {
    #[error("the address is empty")]
    Empty,
    /// Spaces or line breaks inside: a copy error, never trimmed silently.
    #[error("the address has whitespace")]
    Whitespace,
    /// A valid address of another family, for example Tron for Ethereum.
    #[error("the address belongs to another network")]
    OtherNetwork,
    #[error("the address is malformed")]
    Malformed,
    /// Liquid addresses are checked by the wallet, with the app network.
    #[error("liquid addresses are not checked here")]
    Liquid,
}

/// Families an external address can belong to. Formats never overlap, so
/// the result is empty or has one family.
pub fn external_family(address: &str) -> Option<AddressFamily> {
    if is_evm(address) {
        Some(AddressFamily::Evm)
    } else if is_tron(address) {
        Some(AddressFamily::Tron)
    } else if is_solana(address) {
        Some(AddressFamily::Solana)
    } else if is_ton(address) {
        Some(AddressFamily::Ton)
    } else if is_stellar(address) {
        Some(AddressFamily::Stellar)
    } else {
        None
    }
}

/// External networks on which `address` has a valid format. An EVM address
/// fits every EVM network: the user must pick one, never the app.
pub fn candidate_networks(address: &str) -> Vec<StableNetwork> {
    match external_family(address) {
        Some(family) => StableNetwork::EXTERNAL.into_iter().filter(|n| n.family() == family).collect(),
        None => Vec::new(),
    }
}

/// Checks the format of an address on an external network. The address is
/// taken as is: the caller shows it trimmed to the user, and sends the same
/// text it showed.
pub fn check_external_address(network: StableNetwork, address: &str) -> Result<(), AddressIssue> {
    if network.is_liquid() {
        return Err(AddressIssue::Liquid);
    }
    if address.is_empty() {
        return Err(AddressIssue::Empty);
    }
    if address.chars().any(char::is_whitespace) {
        return Err(AddressIssue::Whitespace);
    }
    match external_family(address) {
        Some(family) if family == network.family() => Ok(()),
        Some(_) => Err(AddressIssue::OtherNetwork),
        None => Err(AddressIssue::Malformed),
    }
}

/// `0x` and 40 hex digits. The EIP-55 checksum of a mixed-case address is
/// not verified here (it needs Keccak); the backend checks it.
fn is_evm(a: &str) -> bool {
    a.len() == 42 && a.starts_with("0x") && a[2..].bytes().all(|b| b.is_ascii_hexdigit())
}

/// Base58Check, 21 bytes, version byte 0x41 (`T…`).
fn is_tron(a: &str) -> bool {
    a.len() == 34
        && a.starts_with('T')
        && base58::decode_check(a).is_ok_and(|bytes| bytes.len() == 21 && bytes[0] == 0x41)
}

/// Base58 of a 32-byte public key. Tron and Bitcoin base58 strings decode
/// to other lengths.
fn is_solana(a: &str) -> bool {
    (32..=44).contains(&a.len()) && base58::decode(a).is_ok_and(|bytes| bytes.len() == 32)
}

/// Raw `workchain:hex` or the 48-character user-friendly form: base64 of
/// tag, workchain, 32-byte hash and a CRC16 (XMODEM) of the first 34 bytes.
fn is_ton(a: &str) -> bool {
    if let Some((workchain, hash)) = a.split_once(':') {
        return matches!(workchain, "0" | "-1") && hash.len() == 64 && hash.bytes().all(|b| b.is_ascii_hexdigit());
    }
    if a.len() != 48 {
        return false;
    }
    let Ok(bytes) = URL_SAFE.decode(a).or_else(|_| STANDARD.decode(a)) else {
        return false;
    };
    if bytes.len() != 36 {
        return false;
    }
    // 0x11 bounceable, 0x51 non-bounceable, +0x80 testnet only.
    let tag_ok = matches!(bytes[0], 0x11 | 0x51);
    let workchain_ok = matches!(bytes[1], 0x00 | 0xff);
    let crc = u16::from_be_bytes([bytes[34], bytes[35]]);
    tag_ok && workchain_ok && crc16_xmodem(&bytes[..34]) == crc
}

/// StrKey version byte of an ed25519 account id (`G…`).
const STELLAR_ACCOUNT_VERSION: u8 = 6 << 3;

/// A Stellar account id: StrKey `G…`, 56 characters of base32 (RFC 4648,
/// no padding) of 35 bytes: version byte, 32-byte ed25519 key, and a
/// CRC16 (XMODEM) of the first 33 bytes, little endian. Secret seeds (`S…`),
/// muxed accounts (`M…`) and other StrKey types are refused.
fn is_stellar(a: &str) -> bool {
    if a.len() != 56 || !a.starts_with('G') {
        return false;
    }
    let Some(bytes) = base32_decode(a) else { return false };
    if bytes.len() != 35 || bytes[0] != STELLAR_ACCOUNT_VERSION {
        return false;
    }
    let crc = u16::from_le_bytes([bytes[33], bytes[34]]);
    crc16_xmodem(&bytes[..33]) == crc
}

/// RFC 4648 base32 without padding, upper case only. `None` for any other
/// character, or for leftover bits that are not zero (a non-canonical
/// encoding).
fn base32_decode(text: &str) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(text.len() * 5 / 8);
    let mut buffer: u32 = 0;
    let mut bits: u32 = 0;
    for byte in text.bytes() {
        let value = match byte {
            b'A'..=b'Z' => byte - b'A',
            b'2'..=b'7' => byte - b'2' + 26,
            _ => return None,
        };
        buffer = (buffer << 5) | u32::from(value);
        bits += 5;
        if bits >= 8 {
            bits -= 8;
            out.push((buffer >> bits) as u8);
            buffer &= (1 << bits) - 1;
        }
    }
    (buffer == 0).then_some(out)
}

fn crc16_xmodem(data: &[u8]) -> u16 {
    let mut crc: u16 = 0;
    for &byte in data {
        crc ^= u16::from(byte) << 8;
        for _ in 0..8 {
            crc = if crc & 0x8000 != 0 { (crc << 1) ^ 0x1021 } else { crc << 1 };
        }
    }
    crc
}

#[cfg(test)]
mod tests {
    use super::*;

    // Public, well-known addresses (token contracts, exchange wallets, and
    // the USDC issuer on Stellar).
    const EVM: &str = "0xdAC17F958D2ee523a2206206994597C13D831ec7";
    const TRON: &str = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
    const SOLANA: &str = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB";
    const TON: &str = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs";
    const TON_RAW: &str = "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe";
    const STELLAR: &str = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN";
    const LIQUID: &str =
        "lq1qqvxk052kf3qtkxmrakx50a9gc3smqad2ync54hzntjt980kfej9kkfe0247rp5h4yzmdftsahhw64uy8pzfe7cpg4fgykm7cv";
    const BTC: &str = "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq";

    /// RFC 4648 base32 without padding, for building StrKeys in tests.
    fn base32_encode(bytes: &[u8]) -> String {
        const ALPHABET: &[u8; 32] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        let mut out = String::new();
        let (mut buffer, mut bits) = (0u32, 0u32);
        for &byte in bytes {
            buffer = (buffer << 8) | u32::from(byte);
            bits += 8;
            while bits >= 5 {
                bits -= 5;
                out.push(ALPHABET[((buffer >> bits) & 31) as usize] as char);
            }
            buffer &= (1 << bits) - 1;
        }
        if bits > 0 {
            out.push(ALPHABET[((buffer << (5 - bits)) & 31) as usize] as char);
        }
        out
    }

    /// A StrKey of `version` over `key`, with a valid checksum.
    fn strkey(version: u8, key: &[u8; 32]) -> String {
        let mut bytes = vec![version];
        bytes.extend_from_slice(key);
        let crc = crc16_xmodem(&bytes);
        bytes.extend_from_slice(&crc.to_le_bytes());
        base32_encode(&bytes)
    }

    #[test]
    fn ids_and_coins_match_the_sideshift_list() {
        assert_eq!(StableNetwork::Avalanche.sideshift_id(), "avax");
        assert_eq!(USDT_LIQUID.pair_id(), "usdt-liquid");
        let expected = [
            ("USDT", "usdt-tron"),
            ("USDT", "usdt-solana"),
            ("USDT", "usdt-ethereum"),
            ("USDT", "usdt-bsc"),
            ("USDT0", "usdt0-polygon"),
            ("USDT0", "usdt0-arbitrum"),
            ("USDT", "usdt-optimism"),
            ("USDT", "usdt-avax"),
            ("USDT", "usdt-ton"),
            ("USDC", "usdc-base"),
            ("USDC", "usdc-ethereum"),
            ("USDC", "usdc-solana"),
            ("USDC", "usdc-polygon"),
            ("USDC", "usdc-arbitrum"),
            ("USDC", "usdc-optimism"),
            ("USDC", "usdc-avax"),
            ("USDC", "usdc-bsc"),
            ("USDC", "usdc-stellar"),
        ];
        assert_eq!(ROUTES.len(), expected.len());
        for (asset, (coin, pair)) in ROUTES.into_iter().zip(expected) {
            assert_eq!((asset.sideshift_coin(), asset.pair_id().as_str()), (coin, pair), "{asset:?}");
            assert_eq!(StableAsset::from_sideshift(asset.sideshift_coin(), asset.network.sideshift_id()), Some(asset));
            assert!(!asset.is_liquid(), "{asset:?}");
        }
        assert_eq!(StableAsset::from_sideshift("USDT", "liquid"), Some(USDT_LIQUID));
        assert_eq!(StableAsset::from_sideshift("usdt", " TRON "), Some(StableAsset::usdt(StableNetwork::Tron)));
        assert_eq!(StableAsset::from_sideshift("usdc", "Base"), Some(StableAsset::usdc(StableNetwork::Base)));
        assert_eq!(StableAsset::from_sideshift("USDT", "polygon"), None, "Polygon USDT is USDT0");
        assert_eq!(StableAsset::from_sideshift("USDT0", "polygon"), Some(StableAsset::usdt(StableNetwork::Polygon)));
        assert_eq!(StableAsset::from_sideshift("USDT", "base"), None, "no USDT on Base");
        assert_eq!(StableAsset::from_sideshift("USDT", "stellar"), None);
        assert_eq!(StableAsset::from_sideshift("USDC", "liquid"), None, "no USDC on Liquid");
        assert_eq!(StableAsset::from_sideshift("USDC", "tron"), None);
        assert_eq!(StableAsset::from_sideshift("USDC", "ton"), None);
        assert_eq!(StableAsset::from_sideshift("BTC", "liquid"), None);
        assert!(!StableNetwork::EXTERNAL.contains(&StableNetwork::Liquid));
    }

    #[test]
    fn routes_are_usdt_then_usdc_without_repeats() {
        let usdt: Vec<_> = ROUTES.iter().filter(|a| a.coin == StableCoin::Usdt).map(|a| a.network).collect();
        let usdc: Vec<_> = ROUTES.iter().filter(|a| a.coin == StableCoin::Usdc).map(|a| a.network).collect();
        use StableNetwork::*;
        assert_eq!(usdt, [Tron, Solana, Ethereum, Bsc, Polygon, Arbitrum, Optimism, Avalanche, Ton]);
        assert_eq!(usdc, [Base, Ethereum, Solana, Polygon, Arbitrum, Optimism, Avalanche, Bsc, Stellar]);
        assert!(ROUTES[..9].iter().all(|a| a.coin == StableCoin::Usdt));
        let mut sorted = ROUTES.to_vec();
        sorted.sort();
        sorted.dedup();
        assert_eq!(sorted.len(), ROUTES.len());
        // Every external network has a route.
        for n in StableNetwork::EXTERNAL {
            assert!(ROUTES.iter().any(|a| a.network == n), "{n:?}");
        }
    }

    #[test]
    fn only_ton_and_stellar_need_a_memo() {
        for n in StableNetwork::ALL {
            assert_eq!(n.needs_memo(), matches!(n, StableNetwork::Ton | StableNetwork::Stellar), "{n:?}");
        }
        assert!(StableAsset::usdc(StableNetwork::Stellar).needs_memo());
        assert!(!StableAsset::usdc(StableNetwork::Base).needs_memo());
        assert_eq!(StableCoin::default(), StableCoin::Usdt);
        assert_eq!((StableCoin::Usdt.ticker(), StableCoin::Usdc.ticker()), ("USDT", "USDC"));
    }

    #[test]
    fn each_family_is_recognised() {
        assert_eq!(external_family(EVM), Some(AddressFamily::Evm));
        assert_eq!(external_family(&EVM.to_ascii_lowercase()), Some(AddressFamily::Evm));
        assert_eq!(external_family(TRON), Some(AddressFamily::Tron));
        assert_eq!(external_family(SOLANA), Some(AddressFamily::Solana));
        assert_eq!(external_family(TON), Some(AddressFamily::Ton));
        assert_eq!(external_family(TON_RAW), Some(AddressFamily::Ton));
        assert_eq!(external_family(STELLAR), Some(AddressFamily::Stellar));
        assert_eq!(external_family(LIQUID), None);
        assert_eq!(external_family(BTC), None);
    }

    #[test]
    fn an_evm_address_fits_every_evm_network_and_nothing_else() {
        let networks = candidate_networks(EVM);
        assert_eq!(
            networks,
            vec![
                StableNetwork::Ethereum,
                StableNetwork::Bsc,
                StableNetwork::Polygon,
                StableNetwork::Arbitrum,
                StableNetwork::Optimism,
                StableNetwork::Avalanche,
                StableNetwork::Base
            ]
        );
        assert_eq!(candidate_networks(TRON), vec![StableNetwork::Tron]);
        assert_eq!(candidate_networks(STELLAR), vec![StableNetwork::Stellar]);
        assert!(candidate_networks("hello").is_empty());
        assert_eq!(check_external_address(StableNetwork::Base, EVM), Ok(()));
    }

    #[test]
    fn a_stellar_account_passes_its_strkey_check() {
        assert_eq!(check_external_address(StableNetwork::Stellar, STELLAR), Ok(()));
        let decoded = base32_decode(STELLAR).unwrap();
        assert_eq!((decoded.len(), decoded[0]), (35, 0x30));
        assert_eq!(base32_encode(&decoded), STELLAR, "the decoder round-trips");
        let built = strkey(STELLAR_ACCOUNT_VERSION, &[7; 32]);
        assert!(built.starts_with('G') && built.len() == 56);
        assert_eq!(check_external_address(StableNetwork::Stellar, &built), Ok(()));
    }

    #[test]
    fn a_stellar_key_that_is_not_an_account_is_refused() {
        // A broken checksum: one character of the key changed.
        let mut broken = STELLAR.to_owned();
        broken.replace_range(10..11, if &STELLAR[10..11] == "A" { "B" } else { "A" });
        assert_eq!(check_external_address(StableNetwork::Stellar, &broken), Err(AddressIssue::Malformed));
        // The right key with the checksum bytes swapped (big endian).
        let mut swapped = base32_decode(STELLAR).unwrap();
        swapped.swap(33, 34);
        assert_ne!(swapped[33], swapped[34]);
        assert!(!is_stellar(&base32_encode(&swapped)));
        // A secret seed and a muxed account, with valid checksums.
        let seed = strkey(18 << 3, &[7; 32]);
        assert!(seed.starts_with('S'));
        assert_eq!(check_external_address(StableNetwork::Stellar, &seed), Err(AddressIssue::Malformed));
        let mut forged = seed.clone();
        forged.replace_range(0..1, "G");
        assert_eq!(check_external_address(StableNetwork::Stellar, &forged), Err(AddressIssue::Malformed));
        // Wrong lengths, lower case, padding, a character outside base32.
        for bad in [
            STELLAR[..55].to_owned(),
            format!("{STELLAR}A"),
            STELLAR[..54].to_owned(),
            STELLAR.to_ascii_lowercase(),
            format!("{}=", &STELLAR[..55]),
            STELLAR.replace('Z', "1"),
            STELLAR.replace('Z', "0"),
        ] {
            assert_eq!(check_external_address(StableNetwork::Stellar, &bad), Err(AddressIssue::Malformed), "{bad}");
        }
        assert_eq!(check_external_address(StableNetwork::Stellar, EVM), Err(AddressIssue::OtherNetwork));
        assert_eq!(check_external_address(StableNetwork::Base, STELLAR), Err(AddressIssue::OtherNetwork));
        assert_eq!(check_external_address(StableNetwork::Stellar, TON), Err(AddressIssue::OtherNetwork));
    }

    #[test]
    fn base32_refuses_non_canonical_leftover_bits() {
        assert_eq!(base32_decode("MY"), Some(b"f".to_vec()));
        assert_eq!(base32_decode("MZ"), None, "leftover bits set");
        assert_eq!(base32_decode(""), Some(Vec::new()));
        assert_eq!(base32_decode("my"), None);
    }

    #[test]
    fn a_broken_checksum_or_length_is_malformed() {
        let mut tron = TRON.to_owned();
        tron.replace_range(33..34, "u");
        assert_eq!(check_external_address(StableNetwork::Tron, &tron), Err(AddressIssue::Malformed));
        let mut ton = TON.to_owned();
        ton.replace_range(10..11, "A");
        assert_eq!(check_external_address(StableNetwork::Ton, &ton), Err(AddressIssue::Malformed));
        assert_eq!(check_external_address(StableNetwork::Ethereum, &EVM[..41]), Err(AddressIssue::Malformed));
        assert_eq!(
            check_external_address(StableNetwork::Ethereum, "0xZZ17F958D2ee523a2206206994597C13D831ec7"),
            Err(AddressIssue::Malformed)
        );
        assert_eq!(check_external_address(StableNetwork::Solana, &SOLANA[..20]), Err(AddressIssue::Malformed));
    }

    #[test]
    fn the_wrong_family_whitespace_and_liquid_are_refused() {
        assert_eq!(check_external_address(StableNetwork::Ethereum, TRON), Err(AddressIssue::OtherNetwork));
        assert_eq!(check_external_address(StableNetwork::Tron, EVM), Err(AddressIssue::OtherNetwork));
        assert_eq!(check_external_address(StableNetwork::Solana, TON), Err(AddressIssue::OtherNetwork));
        assert_eq!(check_external_address(StableNetwork::Tron, &format!(" {TRON}")), Err(AddressIssue::Whitespace));
        assert_eq!(check_external_address(StableNetwork::Tron, &format!("{TRON}\n")), Err(AddressIssue::Whitespace));
        assert_eq!(
            check_external_address(StableNetwork::Stellar, &format!("{STELLAR} ")),
            Err(AddressIssue::Whitespace)
        );
        assert_eq!(check_external_address(StableNetwork::Tron, ""), Err(AddressIssue::Empty));
        assert_eq!(check_external_address(StableNetwork::Liquid, LIQUID), Err(AddressIssue::Liquid));
        for n in StableNetwork::EXTERNAL {
            assert_eq!(check_external_address(n, LIQUID), Err(AddressIssue::Malformed), "{n:?}");
            assert_eq!(check_external_address(n, BTC), Err(AddressIssue::Malformed), "{n:?}");
        }
        assert_eq!(check_external_address(StableNetwork::Polygon, EVM), Ok(()));
        assert_eq!(check_external_address(StableNetwork::Ton, TON_RAW), Ok(()));
    }

    #[test]
    fn odd_inputs_never_panic() {
        let long = [
            "é".repeat(48),
            "=".repeat(48),
            "1".repeat(44),
            format!("0x{}", "é".repeat(20)),
            format!("G{}", "é".repeat(27)) + "A",
            format!("G{}", "Z".repeat(55)),
            format!("G{}", "7".repeat(55)),
            format!("G{}", "\u{0}".repeat(55)),
            "G".repeat(56),
        ];
        let short = ["0x", "T", ":", "0:", "-1:", "\u{0}", "G", "S"];
        for input in short.into_iter().chain(long.iter().map(String::as_str)) {
            for n in StableNetwork::ALL {
                let _ = check_external_address(n, input);
            }
            let _ = candidate_networks(input);
            let _ = base32_decode(input);
        }
    }

    #[test]
    fn crc16_matches_the_xmodem_check_value() {
        assert_eq!(crc16_xmodem(b"123456789"), 0x31C3);
    }
}
