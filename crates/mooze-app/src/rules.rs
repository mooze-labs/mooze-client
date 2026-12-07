//! Pure rules every host calls synchronously: PIX fees and limits,
//! taxpayer ids, peg amount checks, cross-chain addresses and amounts,
//! defaults.

use mooze_core::peg::entities::PegServerLimits;
use mooze_core::peg::{evaluate_peg_amount, PegAmountIssue};
use mooze_core::pix::rules::{self, DepositLimits, DepositValidationError, DEPOSIT_POLL_INTERVAL_MS};
use mooze_core::pix::tax_id::{self, CpfValidationError};
use mooze_core::sideshift::{self, USDT_LIQUID_DECIMALS};
use mooze_core::sideswap::protocol::SIDESWAP_API_URL;

use crate::dto::*;

/// Interval between `pix_poll_tick` calls, in milliseconds.
pub fn pix_poll_interval_ms() -> u32 {
    DEPOSIT_POLL_INTERVAL_MS as u32
}

/// Fee breakdown for a deposit of `amount_cents`. Pass the asset price in
/// BRL to get the estimated asset amount.
pub fn pix_fee(amount_cents: u64, has_referral: bool, quote_brl: Option<f64>) -> PixFeeDto {
    // The fee rules take reais. `cents / 100` is the `f64` of the typed
    // decimal, the value they received before amounts moved to cents.
    let amount_brl = amount_cents as f64 / 100.0;
    let fees = rules::deposit_fees_cents(amount_cents, has_referral);
    PixFeeDto {
        fee_rate_percent: rules::fee_rate_percent(amount_brl, has_referral),
        fee_amount: rules::fee_amount(amount_brl, has_referral),
        discounted_amount: rules::discounted_deposit_amount(amount_brl, has_referral),
        estimated_asset_units: quote_brl
            .filter(|q| *q > 0.0)
            .map(|q| rules::estimated_asset_units(amount_brl, has_referral, q)),
        active_tier: rules::active_fee_tier(amount_brl).map(|i| i as u32),
        amount_in_cents: amount_cents,
        fixed_fee: fees.fixed,
        mooze_fee_cents: fees.mooze_cents,
        processor_fee_cents: fees.processor_cents,
        referral_savings_cents: fees.referral_savings_cents,
    }
}

/// Validates a deposit amount in cents against the limits in BRL, compared
/// in whole cents. Pass `None` while the limits load: every positive amount
/// is then valid.
pub fn pix_validate_amount(amount_cents: u64, limits: Option<DepositLimitsDto>) -> DepositValidationDto {
    let limits = limits
        .map(|l| DepositLimits { absolute_min_limit: l.absolute_min_limit, allowed_spending: l.allowed_spending });
    let v = rules::validate_deposit_amount(amount_cents, limits.as_ref());
    DepositValidationDto {
        is_valid: v.is_valid(),
        error: v.error.map(|e| match e {
            DepositValidationError::InvalidAmount => DepositValidationErrorDto::InvalidAmount,
            DepositValidationError::BelowMinimum => DepositValidationErrorDto::BelowMinimum,
            DepositValidationError::AboveTransaction => DepositValidationErrorDto::AboveTransaction,
            DepositValidationError::AboveRemaining => DepositValidationErrorDto::AboveRemaining,
        }),
        limit_amount: v.limit_amount,
    }
}

/// Validates a CPF (11 digits) or CNPJ (14 digits), masked or raw.
/// Returns `None` when valid.
pub fn tax_id_validate(input: String) -> Option<CpfValidationErrorDto> {
    tax_id::validate(&input).map(|e| match e {
        CpfValidationError::Empty => CpfValidationErrorDto::Empty,
        CpfValidationError::Incomplete => CpfValidationErrorDto::Incomplete,
        CpfValidationError::Invalid => CpfValidationErrorDto::Invalid,
    })
}

/// True if `input` is a valid CPF or CNPJ.
pub fn tax_id_is_valid(input: String) -> bool {
    tax_id::is_valid(&input)
}

/// Keeps only the digits.
pub fn tax_id_strip(input: String) -> String {
    tax_id::strip(&input)
}

/// Formats digits as CPF (up to 11) or CNPJ (12 or more).
pub fn tax_id_format(digits: String) -> String {
    tax_id::format_cpf_cnpj(&digits)
}

/// Live input mask (Dart `CpfCnpjInputFormatter`): strips, caps at 14
/// digits, formats.
pub fn tax_id_mask_input(text: String) -> String {
    tax_id::mask_cpf_cnpj_input(&text)
}

/// True if `value` looks like a PIX key or a BR Code payload
/// (Dart `PixKeyDetector`).
pub fn pix_looks_like_key(value: String) -> bool {
    tax_id::looks_like_pix_key(&value)
}

/// Validates a peg amount (Dart `evaluatePegAmount`). The minimum comes
/// from `limits`, or `fallback_minimum_sats` when unknown. A drain is valid
/// when the spendable balance reaches the minimum.
pub fn peg_validate_amount(
    direction: PegDirectionDto,
    amount_sat: Option<u64>,
    spendable_sat: u64,
    limits: Option<PegServerLimitsDto>,
    fallback_minimum_sats: u64,
    drain: bool,
) -> PegAmountValidationDto {
    let limits = limits.map(PegServerLimits::from);
    let v =
        evaluate_peg_amount(direction.into(), amount_sat, spendable_sat, limits.as_ref(), fallback_minimum_sats, drain);
    PegAmountValidationDto {
        has_amount: v.has_amount,
        is_valid: v.is_valid,
        issue: v.issue.map(|i| match i {
            PegAmountIssue::BelowMinimum => PegAmountIssueDto::BelowMinimum,
            PegAmountIssue::AboveBalance => PegAmountIssueDto::AboveBalance,
        }),
        minimum_sats: v.minimum_sats,
        maximum_sats: v.maximum_sats,
        shows_issue: v.shows_issue(),
    }
}

/// Default SideSwap endpoint.
pub fn sideswap_default_url() -> String {
    SIDESWAP_API_URL.to_owned()
}

/// The smallest amount, in sats, a Bitcoin send to `address` may pay: the
/// dust limit of its address type, which BDK enforces when it builds the
/// send. The form checks it first, to name the minimum. `None` for text
/// that is not a Bitcoin address.
pub fn bitcoin_min_send_sat(address: String) -> Option<u64> {
    mooze_core::wallet::bitcoin::min_send_sat(&address)
}

/// Checks the format of an address on an external network. `None` when the
/// format is valid. The address is taken as is: send the same text that was
/// checked.
pub fn sideshift_check_address(network: StableNetworkDto, address: String) -> Option<AddressIssueDto> {
    sideshift::check_external_address(network.into(), &address).err().map(Into::into)
}

/// External networks on which `address` has a valid format, in display
/// order. An EVM address fits every EVM network: the user picks one.
pub fn sideshift_candidate_networks(address: String) -> Vec<StableNetworkDto> {
    sideshift::candidate_networks(&address).into_iter().map(Into::into).collect()
}

/// USDT-Liquid base units of a decimal text (8 decimals). `None` when the
/// text is not a plain decimal or has more than 8 decimals: never rounded.
pub fn sideshift_parse_units(text: String) -> Option<u64> {
    sideshift::parse_units(&text, USDT_LIQUID_DECIMALS).ok()
}

/// Decimal text of USDT-Liquid base units, without trailing zeros.
pub fn sideshift_format_units(units: u64) -> String {
    sideshift::format_units(units, USDT_LIQUID_DECIMALS)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cross_chain_helpers_wrap_the_core_rules() {
        let tron = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t";
        assert_eq!(sideshift_check_address(StableNetworkDto::Tron, tron.into()), None);
        assert_eq!(sideshift_check_address(StableNetworkDto::Solana, tron.into()), Some(AddressIssueDto::OtherNetwork));
        assert_eq!(sideshift_check_address(StableNetworkDto::Tron, String::new()), Some(AddressIssueDto::Empty));
        assert_eq!(
            sideshift_check_address(StableNetworkDto::Tron, format!("{tron} ")),
            Some(AddressIssueDto::Whitespace)
        );
        assert_eq!(sideshift_check_address(StableNetworkDto::Tron, "T123".into()), Some(AddressIssueDto::Malformed));
        assert_eq!(sideshift_check_address(StableNetworkDto::Liquid, tron.into()), Some(AddressIssueDto::Liquid));
        assert_eq!(sideshift_candidate_networks(tron.into()), [StableNetworkDto::Tron]);
        assert!(sideshift_candidate_networks("nope".into()).is_empty());
        let evm = sideshift_candidate_networks("0x52908400098527886E0F7030069857D2E4169EE7".into());
        assert!(evm.len() > 1 && evm.contains(&StableNetworkDto::Ethereum), "{evm:?}");
        assert_eq!(evm.last(), Some(&StableNetworkDto::Base));
        let stellar = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN";
        assert_eq!(sideshift_candidate_networks(stellar.into()), [StableNetworkDto::Stellar]);
        assert_eq!(sideshift_check_address(StableNetworkDto::Stellar, stellar.into()), None);
        assert_eq!(
            sideshift_check_address(StableNetworkDto::Stellar, stellar[..55].into()),
            Some(AddressIssueDto::Malformed)
        );

        assert_eq!(sideshift_parse_units("100.5".into()), Some(10_050_000_000));
        assert_eq!(sideshift_parse_units("0.00000001".into()), Some(1));
        assert_eq!(sideshift_parse_units("0.000000001".into()), None, "never rounded");
        assert_eq!(sideshift_parse_units("1,5".into()), None);
        assert_eq!(sideshift_parse_units("-1".into()), None);
        assert_eq!(sideshift_format_units(10_050_000_000), "100.5");
        assert_eq!(sideshift_format_units(1), "0.00000001");
        assert_eq!(sideshift_format_units(0), "0");
    }

    #[test]
    fn the_bitcoin_minimum_is_the_dust_limit_of_the_address() {
        assert_eq!(bitcoin_min_send_sat("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq".into()), Some(294));
        assert_eq!(bitcoin_min_send_sat("1BvBMSEYstWetqTFn5Au4m4GFg7xJaNVN2".into()), Some(546));
        assert_eq!(bitcoin_min_send_sat("lq1qq".into()), None);
    }

    #[test]
    fn pure_helpers_match_the_dart_rules() {
        assert!(tax_id_is_valid("529.982.247-25".into()));
        assert!(!tax_id_is_valid("111.111.111-11".into()));
        assert_eq!(tax_id_strip("529.982.247-25".into()), "52998224725");
        assert_eq!(tax_id_format("52998224725".into()), "529.982.247-25");
        assert_eq!(tax_id_mask_input("5299822472512345678".into()).len(), 18);
        assert_eq!(pix_poll_interval_ms(), 30_000);
        assert!(pix_fee(10_000, false, Some(5.0)).estimated_asset_units.is_some());
        assert!(!pix_validate_amount(0, None).is_valid);
        assert!(sideswap_default_url().starts_with("wss://"));
    }

    /// The fee of every deposit from R$ 0,01 to R$ 5.000,00 in cents is the
    /// fee the rules give for its reais as typed, and the breakdown keeps
    /// the cents asked for.
    #[test]
    fn pix_fee_in_cents_matches_the_fee_rules_in_reais() {
        for cents in 1..=500_000u64 {
            let reais: f64 = format!("{}.{:02}", cents / 100, cents % 100).parse().unwrap();
            for has_referral in [false, true] {
                let fee = pix_fee(cents, has_referral, Some(5.0));
                assert_eq!(fee.amount_in_cents, cents);
                assert_eq!(fee.fee_amount.to_bits(), rules::fee_amount(reais, has_referral).to_bits(), "{reais}");
                assert_eq!(
                    fee.discounted_amount.to_bits(),
                    rules::discounted_deposit_amount(reais, has_referral).to_bits(),
                    "{reais}"
                );
                assert_eq!(fee.fee_rate_percent, rules::fee_rate_percent(reais, has_referral));
                assert_eq!(fee.active_tier, rules::active_fee_tier(reais).map(|i| i as u32));
            }
        }
    }

    #[test]
    fn pix_fee_tiers_at_the_cent_boundaries() {
        assert_eq!(pix_fee(0, false, None).active_tier, None);
        assert_eq!(pix_fee(5499, false, None).active_tier, Some(0));
        assert_eq!(pix_fee(5500, false, None).active_tier, Some(0));
        assert_eq!(pix_fee(5501, false, None).active_tier, Some(1));
        assert_eq!(pix_fee(5500, false, None).fee_amount, 2.0);
        assert_eq!(pix_fee(49_999, false, None).active_tier, Some(1));
        assert_eq!(pix_fee(50_000, false, None).active_tier, Some(2));
    }

    /// The fee lines of the deposit screens, in cents, around R$ 55,00:
    /// fixed up to and at it, the percent fee from the next cent.
    #[test]
    fn pix_fee_lines_in_cents_at_the_fixed_fee_boundary() {
        let lines = |cents, has_referral| {
            let f = pix_fee(cents, has_referral, None);
            (f.fixed_fee, f.mooze_fee_cents, f.processor_fee_cents, f.referral_savings_cents)
        };
        for has_referral in [false, true] {
            assert_eq!(lines(5499, has_referral), (true, 100, 100, 0));
            assert_eq!(lines(5500, has_referral), (true, 100, 100, 0));
        }
        assert_eq!(lines(5501, false), (false, 193, 100, 0));
        assert_eq!(lines(5501, true), (false, 164, 100, 29));
        assert_eq!(lines(5700, false), (false, 200, 100, 0));
    }

    #[test]
    fn pix_validate_amount_checks_the_limits_in_cents() {
        let limits = Some(DepositLimitsDto { absolute_min_limit: 19.99, allowed_spending: 64.35 });
        let v = pix_validate_amount(1998, limits);
        assert_eq!((v.error, v.limit_amount), (Some(DepositValidationErrorDto::BelowMinimum), Some(19.99)));
        assert!(pix_validate_amount(1999, limits).is_valid);
        assert!(pix_validate_amount(6435, limits).is_valid);
        let v = pix_validate_amount(6436, limits);
        assert_eq!((v.error, v.limit_amount), (Some(DepositValidationErrorDto::AboveTransaction), Some(64.35)));
        assert!(pix_validate_amount(1, None).is_valid);
        assert_eq!(pix_validate_amount(0, limits).error, Some(DepositValidationErrorDto::InvalidAmount));
    }
}
