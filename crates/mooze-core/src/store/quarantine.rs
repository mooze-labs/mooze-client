//! Records that cannot be decoded.
//!
//! A list skips a record it cannot decode, so one bad record hides none
//! of the others. The record stays where it is: nothing is deleted, and a
//! newer app version that wrote it can still read it. The first time a
//! list meets it, a copy goes under [`QUARANTINE_PREFIX`] with a warning
//! that names the key, the size and the kind of error, never the content:
//! records hold addresses, CPFs and signed transactions. The crate does
//! no I/O of its own and has no logger, so the warning is kept with the
//! copy, where support finds it ([`quarantined`]).

use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};

use crate::ports::KvStore;
use crate::Result;

/// Prefix of the copies. They hold wallet data, so a wallet wipe deletes
/// them too.
pub const QUARANTINE_PREFIX: &str = "quarantine/";

/// The key of the copy of the record at `key`.
pub fn quarantine_key(key: &str) -> String {
    format!("{QUARANTINE_PREFIX}{key}")
}

/// The copy of a record that could not be decoded.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QuarantinedRecord {
    /// Where the record was found.
    pub key: String,
    /// Why it could not be decoded: the key, the size and the kind of
    /// error, without any of its content.
    pub warning: String,
    /// The raw bytes, hex.
    pub raw_hex: String,
}

/// Decodes the JSON record `bytes` read at `key`. A record that does not
/// decode is set aside ([`quarantine`]) and reads as `None`.
pub async fn decode_or_quarantine<K: KvStore, T: DeserializeOwned>(kv: &K, key: &str, bytes: &[u8]) -> Option<T> {
    match serde_json::from_slice(bytes) {
        Ok(value) => Some(value),
        Err(e) => {
            quarantine(kv, key, bytes, &e).await;
            None
        }
    }
}

/// Copies the unreadable record at `key` under [`quarantine_key`], once
/// for the same bytes.
///
/// Best effort: when the copy cannot be written, the list still returns
/// the readable records, and the record itself stays in place.
pub async fn quarantine<K: KvStore>(kv: &K, key: &str, raw: &[u8], cause: &serde_json::Error) {
    let copy = QuarantinedRecord { key: key.to_owned(), warning: warning(key, raw.len(), cause), raw_hex: hex(raw) };
    let at = quarantine_key(key);
    if let Ok(Some(existing)) = kv.get(&at).await {
        if serde_json::from_slice::<QuarantinedRecord>(&existing).is_ok_and(|q| q.raw_hex == copy.raw_hex) {
            return;
        }
    }
    if let Ok(bytes) = serde_json::to_vec(&copy) {
        let _ = kv.put(&at, bytes).await;
    }
}

/// Every copy, in key order. Copies that do not decode are left out.
pub async fn quarantined<K: KvStore>(kv: &K) -> Result<Vec<QuarantinedRecord>> {
    let mut out = Vec::new();
    for key in kv.list_keys(QUARANTINE_PREFIX).await? {
        if let Some(copy) = kv.get(&key).await?.and_then(|b| serde_json::from_slice(&b).ok()) {
            out.push(copy);
        }
    }
    Ok(out)
}

/// The warning for an unreadable record. serde's own message can quote
/// the content (`unknown variant "..."`), so only its category and
/// position are kept.
fn warning(key: &str, size: usize, cause: &serde_json::Error) -> String {
    let kind = match cause.classify() {
        serde_json::error::Category::Io => "io",
        serde_json::error::Category::Syntax => "syntax",
        serde_json::error::Category::Data => "data",
        serde_json::error::Category::Eof => "truncated",
    };
    format!(
        "unreadable record at {key} ({size} bytes): {kind} error at line {} column {}",
        cause.line(),
        cause.column()
    )
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{block_on, MemoryKv};

    #[derive(Debug, PartialEq, Deserialize)]
    struct Row {
        amount: u64,
    }

    fn decode(kv: &MemoryKv, key: &str, bytes: &[u8]) -> Option<Row> {
        block_on(decode_or_quarantine(kv, key, bytes))
    }

    #[test]
    fn a_readable_record_is_decoded_and_nothing_is_set_aside() {
        let kv = MemoryKv::new();
        assert_eq!(decode(&kv, "rows/1", br#"{"amount": 5}"#), Some(Row { amount: 5 }));
        assert!(block_on(kv.list_keys(QUARANTINE_PREFIX)).unwrap().is_empty());
    }

    #[test]
    fn an_unreadable_record_is_copied_aside_with_a_warning_without_its_content() {
        let kv = MemoryKv::new();
        let raw = br#"{"amount": "CPF 123.456.789-09"}"#;
        assert_eq!(decode(&kv, "rows/1", raw), None);

        let copies = block_on(quarantined(&kv)).unwrap();
        assert_eq!(copies.len(), 1);
        let copy = &copies[0];
        assert_eq!(copy.key, "rows/1");
        assert_eq!(copy.raw_hex, hex(raw), "the raw bytes are kept");
        assert!(copy.warning.starts_with(&format!("unreadable record at rows/1 ({} bytes): data error", raw.len())));
        assert!(!copy.warning.contains("123"), "{}", copy.warning);
        assert_eq!(block_on(kv.list_keys("")).unwrap(), ["quarantine/rows/1"], "nothing else is written or deleted");
    }

    #[test]
    fn the_copy_is_written_once_per_content() {
        let kv = MemoryKv::new();
        assert_eq!(decode(&kv, "rows/1", b"{"), None);
        let first = block_on(kv.get("quarantine/rows/1")).unwrap().unwrap();
        // The same bytes again leave the copy alone: a list meets the
        // record every time it runs.
        let mut marked: QuarantinedRecord = serde_json::from_slice(&first).unwrap();
        marked.warning = "first".into();
        block_on(kv.put("quarantine/rows/1", serde_json::to_vec(&marked).unwrap())).unwrap();
        assert_eq!(decode(&kv, "rows/1", b"{"), None);
        assert_eq!(block_on(quarantined(&kv)).unwrap(), [marked]);

        // Other bytes at the same key replace the copy.
        assert_eq!(decode(&kv, "rows/1", b"[1"), None);
        let copies = block_on(quarantined(&kv)).unwrap();
        assert_eq!(copies[0].raw_hex, "5b31");
        assert!(copies[0].warning.contains("truncated error"), "{}", copies[0].warning);
    }

    #[test]
    fn the_warning_names_the_kind_of_error() {
        let kv = MemoryKv::new();
        for (raw, kind) in [(&b"not json"[..], "syntax"), (b"{\"amount\": 1", "truncated"), (b"[]", "data")] {
            decode(&kv, "k", raw);
            let copy = block_on(quarantined(&kv)).unwrap().remove(0);
            assert!(copy.warning.contains(&format!("{kind} error at line 1")), "{raw:?}: {}", copy.warning);
        }
    }

    #[test]
    fn a_copy_that_does_not_decode_is_left_out_of_the_list() {
        let kv = MemoryKv::new();
        decode(&kv, "a", b"{");
        block_on(kv.put("quarantine/b", b"broken".to_vec())).unwrap();
        assert_eq!(block_on(quarantined(&kv)).unwrap().len(), 1);
    }
}
