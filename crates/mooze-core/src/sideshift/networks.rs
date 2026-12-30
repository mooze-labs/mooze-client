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
//! and `stellar`, among others, and not on Liquid.
//!
//! The app offers only what the backend accepts. It refuses USDT on Polygon
//! and Arbitrum (`USDT0`), and every memo, so TON and Stellar are not
//! networks here.

use bdk_wallet::bitcoin::base58;
use serde::{Deserialize, Serialize};

/// SideShift ticker of Tether USD.
pub const USDT_COIN: &str = "USDT";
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
    Base,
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
}

impl StableNetwork {
    /// Every network, Liquid first.
    pub const ALL: [StableNetwork; 10] = [
        StableNetwork::Liquid,
        StableNetwork::Ethereum,
        StableNetwork::Tron,
        StableNetwork::Bsc,
        StableNetwork::Solana,
        StableNetwork::Polygon,
        StableNetwork::Arbitrum,
        StableNetwork::Optimism,
        StableNetwork::Avalanche,
        StableNetwork::Base,
    ];

    /// The networks on the other side of a transfer.
    pub const EXTERNAL: [StableNetwork; 9] = [
        StableNetwork::Ethereum,
        StableNetwork::Tron,
        StableNetwork::Bsc,
        StableNetwork::Solana,
        StableNetwork::Polygon,
        StableNetwork::Arbitrum,
        StableNetwork::Optimism,
        StableNetwork::Avalanche,
        StableNetwork::Base,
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
            StableNetwork::Base => "base",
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
            StableNetwork::Base => "Base",
        }
    }

    /// Token standard that cards and exchanges print next to the network.
    /// The rollups and Avalanche have no name in common use.
    pub fn token_standard(self) -> Option<&'static str> {
        match self {
            StableNetwork::Ethereum => Some("ERC-20"),
            StableNetwork::Tron => Some("TRC-20"),
            StableNetwork::Bsc => Some("BEP-20"),
            StableNetwork::Solana => Some("SPL"),
            _ => None,
        }
    }

    /// Address family of the network.
    pub fn family(self) -> AddressFamily {
        match self {
            StableNetwork::Liquid => AddressFamily::Liquid,
            StableNetwork::Tron => AddressFamily::Tron,
            StableNetwork::Solana => AddressFamily::Solana,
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
/// the asset with [`USDT_LIQUID`]. The backend answers `pair_not_allowed`
/// to any other.
pub const ROUTES: [StableAsset; 14] = [
    StableAsset::usdt(StableNetwork::Tron),
    StableAsset::usdt(StableNetwork::Solana),
    StableAsset::usdt(StableNetwork::Ethereum),
    StableAsset::usdt(StableNetwork::Bsc),
    StableAsset::usdt(StableNetwork::Optimism),
    StableAsset::usdt(StableNetwork::Avalanche),
    StableAsset::usdc(StableNetwork::Base),
    StableAsset::usdc(StableNetwork::Ethereum),
    StableAsset::usdc(StableNetwork::Solana),
    StableAsset::usdc(StableNetwork::Polygon),
    StableAsset::usdc(StableNetwork::Arbitrum),
    StableAsset::usdc(StableNetwork::Optimism),
    StableAsset::usdc(StableNetwork::Avalanche),
    StableAsset::usdc(StableNetwork::Bsc),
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

    /// SideShift ticker of the coin, the same on every network of the
    /// [`ROUTES`].
    pub fn sideshift_coin(self) -> &'static str {
        self.coin.ticker()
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

#[cfg(test)]
mod tests {
    use super::*;

    // Public, well-known addresses (token contracts and exchange wallets).
    const EVM: &str = "0xdAC17F958D2ee523a2206206994597C13D831ec7";
    const TRON: &str = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
    const SOLANA: &str = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB";
    const TON: &str = "EQCxE6mUtQJKFnGfaROTKOt1lZbDiiX1kCixRv7Nw2Id_sDs";
    const TON_RAW: &str = "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe";
    const STELLAR: &str = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN";
    const LIQUID: &str =
        "lq1qqvxk052kf3qtkxmrakx50a9gc3smqad2ync54hzntjt980kfej9kkfe0247rp5h4yzmdftsahhw64uy8pzfe7cpg4fgykm7cv";
    const BTC: &str = "bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq";

    #[test]
    fn ids_and_coins_match_the_sideshift_list() {
        assert_eq!(StableNetwork::Avalanche.sideshift_id(), "avax");
        assert_eq!(USDT_LIQUID.pair_id(), "usdt-liquid");
        let expected = [
            ("USDT", "usdt-tron"),
            ("USDT", "usdt-solana"),
            ("USDT", "usdt-ethereum"),
            ("USDT", "usdt-bsc"),
            ("USDT", "usdt-optimism"),
            ("USDT", "usdt-avax"),
            ("USDC", "usdc-base"),
            ("USDC", "usdc-ethereum"),
            ("USDC", "usdc-solana"),
            ("USDC", "usdc-polygon"),
            ("USDC", "usdc-arbitrum"),
            ("USDC", "usdc-optimism"),
            ("USDC", "usdc-avax"),
            ("USDC", "usdc-bsc"),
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
        // Refused by the backend.
        for (coin, network) in [("USDT0", "polygon"), ("USDT0", "arbitrum"), ("USDT", "ton"), ("USDC", "stellar")] {
            assert_eq!(StableAsset::from_sideshift(coin, network), None, "{coin} {network}");
        }
        assert_eq!(StableAsset::from_sideshift("USDT", "polygon"), None);
        assert_eq!(StableAsset::from_sideshift("USDT", "base"), None, "no USDT on Base");
        assert_eq!(StableAsset::from_sideshift("USDC", "liquid"), None, "no USDC on Liquid");
        assert_eq!(StableAsset::from_sideshift("USDC", "tron"), None);
        assert_eq!(StableAsset::from_sideshift("BTC", "liquid"), None);
        assert!(!StableNetwork::EXTERNAL.contains(&StableNetwork::Liquid));
    }

    #[test]
    fn routes_are_usdt_then_usdc_without_repeats() {
        let usdt: Vec<_> = ROUTES.iter().filter(|a| a.coin == StableCoin::Usdt).map(|a| a.network).collect();
        let usdc: Vec<_> = ROUTES.iter().filter(|a| a.coin == StableCoin::Usdc).map(|a| a.network).collect();
        use StableNetwork::*;
        assert_eq!(usdt, [Tron, Solana, Ethereum, Bsc, Optimism, Avalanche]);
        assert_eq!(usdc, [Base, Ethereum, Solana, Polygon, Arbitrum, Optimism, Avalanche, Bsc]);
        assert!(ROUTES[..6].iter().all(|a| a.coin == StableCoin::Usdt));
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
    fn coins_have_their_tickers() {
        assert_eq!(StableCoin::default(), StableCoin::Usdt);
        assert_eq!((StableCoin::Usdt.ticker(), StableCoin::Usdc.ticker()), ("USDT", "USDC"));
    }

    #[test]
    fn each_family_is_recognised() {
        assert_eq!(external_family(EVM), Some(AddressFamily::Evm));
        assert_eq!(external_family(&EVM.to_ascii_lowercase()), Some(AddressFamily::Evm));
        assert_eq!(external_family(TRON), Some(AddressFamily::Tron));
        assert_eq!(external_family(SOLANA), Some(AddressFamily::Solana));
        // Networks the app does not send to.
        for other in [TON, TON_RAW, STELLAR] {
            assert_eq!(external_family(other), None, "{other}");
        }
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
        assert!(candidate_networks(STELLAR).is_empty());
        assert!(candidate_networks("hello").is_empty());
        assert_eq!(check_external_address(StableNetwork::Base, EVM), Ok(()));
    }

    #[test]
    fn a_broken_checksum_or_length_is_malformed() {
        let mut tron = TRON.to_owned();
        tron.replace_range(33..34, "u");
        assert_eq!(check_external_address(StableNetwork::Tron, &tron), Err(AddressIssue::Malformed));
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
        assert_eq!(check_external_address(StableNetwork::Solana, TON), Err(AddressIssue::Malformed));
        assert_eq!(check_external_address(StableNetwork::Tron, &format!(" {TRON}")), Err(AddressIssue::Whitespace));
        assert_eq!(check_external_address(StableNetwork::Tron, &format!("{TRON}\n")), Err(AddressIssue::Whitespace));
        assert_eq!(check_external_address(StableNetwork::Tron, ""), Err(AddressIssue::Empty));
        assert_eq!(check_external_address(StableNetwork::Liquid, LIQUID), Err(AddressIssue::Liquid));
        for n in StableNetwork::EXTERNAL {
            assert_eq!(check_external_address(n, LIQUID), Err(AddressIssue::Malformed), "{n:?}");
            assert_eq!(check_external_address(n, BTC), Err(AddressIssue::Malformed), "{n:?}");
        }
        assert_eq!(check_external_address(StableNetwork::Polygon, EVM), Ok(()));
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
        }
    }
}
