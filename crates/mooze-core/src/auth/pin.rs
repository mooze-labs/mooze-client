//! PIN hashing with a memory-hard KDF.
//!
//! A six-digit PIN has a million values, so its hash must be slow and
//! memory-hard to resist an offline search of a stolen secure store. The
//! hash is scrypt, kept as versioned text:
//!
//! ```text
//! v2$scrypt$ln=14,r=8,p=5$<salt base64>$<hash base64>
//! ```
//!
//! The parameters travel in the text, so a later raise still verifies the
//! hashes stored before it. `ln=14, r=8, p=5` uses 16 MiB and is OWASP's
//! scrypt row equivalent to Argon2id with 19 MiB and two passes.
//!
//! The legacy format (v1, salted SHA-256) is verified and migrated by the
//! app's PIN service. Nothing here writes it.

use super::b64;
use crate::{Error, Result};

/// Tag that opens every v2 hash.
pub const PIN_HASH_V2_PREFIX: &str = "v2$scrypt$";
/// scrypt cost: N = 2^14.
pub const PIN_KDF_LOG_N: u8 = 14;
/// scrypt block size.
pub const PIN_KDF_R: u32 = 8;
/// scrypt parallelism (run in sequence here).
pub const PIN_KDF_P: u32 = 5;
/// Minimum PIN length the app accepts.
pub const MIN_PIN_LENGTH: usize = 6;

const SALT_LEN: usize = 16;
const HASH_LEN: usize = 32;

// Upper bounds for parameters read back from storage, so a damaged value
// cannot ask for gigabytes.
const MAX_LOG_N: u8 = 20;
const MAX_R: u32 = 32;
const MAX_P: u32 = 16;

/// Hashes `pin` with a fresh random salt and the current parameters.
pub fn hash_pin(pin: &str) -> Result<String> {
    let salt: [u8; SALT_LEN] = bdk_wallet::bitcoin::secp256k1::rand::random();
    hash_pin_with(pin, &salt, PIN_KDF_LOG_N, PIN_KDF_R, PIN_KDF_P)
}

/// [`hash_pin`] with a given salt and parameters.
pub fn hash_pin_with(pin: &str, salt: &[u8], log_n: u8, r: u32, p: u32) -> Result<String> {
    if pin.chars().count() < MIN_PIN_LENGTH {
        return Err(Error::invalid(format!("PIN must have at least {MIN_PIN_LENGTH} characters")));
    }
    if salt.len() < SALT_LEN {
        return Err(Error::invalid(format!("PIN salt must have at least {SALT_LEN} bytes")));
    }
    let hash = derive(pin, salt, log_n, r, p)?;
    Ok(format!("{PIN_HASH_V2_PREFIX}ln={log_n},r={r},p={p}${}${}", b64::encode(salt), b64::encode(&hash)))
}

/// Whether `pin` matches the v2 hash `stored`. The comparison takes the
/// same time wherever the hashes differ. A malformed `stored` is an error,
/// never a match.
pub fn verify_pin(pin: &str, stored: &str) -> Result<bool> {
    let parsed = parse(stored)?;
    let hash = derive(pin, &parsed.salt, parsed.log_n, parsed.r, parsed.p)?;
    Ok(constant_time_eq(&hash, &parsed.hash))
}

/// Whether `stored` is a v2 hash with parameters below the current ones,
/// so the app should rehash it after the next successful check.
pub fn pin_hash_needs_upgrade(stored: &str) -> bool {
    match parse(stored) {
        Ok(p) => (p.log_n, p.r, p.p) < (PIN_KDF_LOG_N, PIN_KDF_R, PIN_KDF_P),
        Err(_) => true,
    }
}

struct Parsed {
    log_n: u8,
    r: u32,
    p: u32,
    salt: Vec<u8>,
    hash: Vec<u8>,
}

fn malformed(why: &str) -> Error {
    Error::invalid(format!("malformed PIN hash: {why}"))
}

fn parse(stored: &str) -> Result<Parsed> {
    let rest = stored.strip_prefix(PIN_HASH_V2_PREFIX).ok_or_else(|| malformed("not v2"))?;
    let mut parts = rest.split('$');
    let (Some(params), Some(salt), Some(hash), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else {
        return Err(malformed("expected params, salt and hash"));
    };
    let (mut log_n, mut r, mut p) = (None, None, None);
    for pair in params.split(',') {
        match pair.split_once('=') {
            Some(("ln", v)) => log_n = v.parse::<u8>().ok(),
            Some(("r", v)) => r = v.parse::<u32>().ok(),
            Some(("p", v)) => p = v.parse::<u32>().ok(),
            _ => return Err(malformed("unknown parameter")),
        }
    }
    let (Some(log_n), Some(r), Some(p)) = (log_n, r, p) else {
        return Err(malformed("missing parameter"));
    };
    if log_n == 0 || log_n > MAX_LOG_N || r == 0 || r > MAX_R || p == 0 || p > MAX_P {
        return Err(malformed("parameter out of range"));
    }
    let salt = b64::decode(salt).map_err(|_| malformed("salt"))?;
    let hash = b64::decode(hash).map_err(|_| malformed("hash"))?;
    if salt.len() < SALT_LEN || hash.len() != HASH_LEN {
        return Err(malformed("salt or hash length"));
    }
    Ok(Parsed { log_n, r, p, salt, hash })
}

fn derive(pin: &str, salt: &[u8], log_n: u8, r: u32, p: u32) -> Result<[u8; HASH_LEN]> {
    let params = scrypt::Params::new(log_n, r, p, HASH_LEN).map_err(|e| Error::invalid(format!("scrypt: {e}")))?;
    let mut out = [0u8; HASH_LEN];
    scrypt::scrypt(pin.as_bytes(), salt, &params, &mut out).map_err(|e| Error::invalid(format!("scrypt: {e}")))?;
    Ok(out)
}

/// Equal-length comparison whose time does not depend on where the inputs
/// differ.
fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let diff = a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y));
    std::hint::black_box(diff) == 0
}

#[cfg(test)]
mod tests {
    use super::*;

    // Cheap parameters keep the unit tests fast; the format and the checks
    // do not depend on the cost.
    const SALT: [u8; 16] = [7; 16];

    fn cheap(pin: &str) -> String {
        hash_pin_with(pin, &SALT, 4, 8, 1).unwrap()
    }

    #[test]
    fn scrypt_matches_the_rfc_7914_vector() {
        // RFC 7914, section 12: P = "password", S = "NaCl", N = 1024, r = 8, p = 16.
        let params = scrypt::Params::new(10, 8, 16, 64).unwrap();
        let mut out = [0u8; 64];
        scrypt::scrypt(b"password", b"NaCl", &params, &mut out).unwrap();
        assert_eq!(out[..8], [0xfd, 0xba, 0xbe, 0x1c, 0x9d, 0x34, 0x72, 0x00], "first bytes of the RFC 7914 vector");
    }

    #[test]
    fn the_hash_is_versioned_text_with_its_parameters() {
        let stored = cheap("123456");
        assert!(stored.starts_with("v2$scrypt$ln=4,r=8,p=1$"), "{stored}");
        assert_eq!(stored.split('$').count(), 5);
    }

    #[test]
    fn the_right_pin_verifies_and_a_wrong_one_does_not() {
        let stored = cheap("123456");
        assert!(verify_pin("123456", &stored).unwrap());
        assert!(!verify_pin("123457", &stored).unwrap());
        assert!(!verify_pin("", &stored).unwrap());
    }

    #[test]
    fn the_salt_changes_the_hash() {
        let a = hash_pin_with("123456", &[1; 16], 4, 8, 1).unwrap();
        let b = hash_pin_with("123456", &[2; 16], 4, 8, 1).unwrap();
        assert_ne!(a, b);
    }

    #[test]
    fn a_fresh_hash_uses_a_random_salt_and_the_current_parameters() {
        let a = hash_pin("123456").unwrap();
        let b = hash_pin("123456").unwrap();
        assert_ne!(a, b);
        assert!(a.starts_with("v2$scrypt$ln=14,r=8,p=5$"), "{a}");
        assert!(verify_pin("123456", &a).unwrap());
        assert!(!pin_hash_needs_upgrade(&a));
    }

    #[test]
    fn short_pins_and_short_salts_are_refused() {
        assert!(hash_pin_with("12345", &SALT, 4, 8, 1).is_err());
        assert!(hash_pin_with("123456", &[1; 8], 4, 8, 1).is_err());
    }

    #[test]
    fn malformed_hashes_are_errors_never_matches() {
        let good = cheap("123456");
        let tampered_params = good.replace("ln=4", "ln=40");
        let mut cases = vec![
            String::new(),
            "v1$abc".to_string(),
            // The legacy SHA-256 hex.
            "8d969eef6ecad3c29a3a629280e686cf0c3f5d5a86aff3ca12020c923adc6c92".to_string(),
            good.replacen("v2$scrypt$", "v2$argon2$", 1),
            good.replace("ln=4,", ""),
            good.replace("ln=4", "ln=4,x=1"),
            tampered_params,
            format!("{good}$extra"),
        ];
        let parts: Vec<&str> = good.split('$').collect();
        cases.push(format!("{}${}${}$AAAA${}", parts[0], parts[1], parts[2], parts[4]));
        cases.push(format!("{}${}${}${}$AAAA", parts[0], parts[1], parts[2], parts[3]));
        for stored in cases {
            assert!(verify_pin("123456", &stored).is_err(), "{stored}");
        }
    }

    #[test]
    fn a_flipped_hash_byte_does_not_match() {
        let good = cheap("123456");
        let parts: Vec<&str> = good.split('$').collect();
        let mut hash = b64::decode(parts[4]).unwrap();
        hash[31] ^= 1;
        let flipped = format!("{}${}${}${}${}", parts[0], parts[1], parts[2], parts[3], b64::encode(&hash));
        assert!(!verify_pin("123456", &flipped).unwrap());
    }

    #[test]
    fn older_parameters_ask_for_an_upgrade() {
        assert!(pin_hash_needs_upgrade(&cheap("123456")));
        assert!(pin_hash_needs_upgrade("not a hash"));
    }

    #[test]
    fn constant_time_eq_compares_whole_inputs() {
        assert!(constant_time_eq(b"abc", b"abc"));
        assert!(!constant_time_eq(b"abc", b"abd"));
        assert!(!constant_time_eq(b"abc", b"ab"));
    }
}
