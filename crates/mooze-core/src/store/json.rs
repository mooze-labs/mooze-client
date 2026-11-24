//! Typed JSON helpers over [`KvStore`].
//!
//! Every store in the crate serializes its records as JSON under a key prefix.
//! Corrupt values surface as [`Error::Storage`].

use serde::de::DeserializeOwned;
use serde::Serialize;

use super::quarantine::decode_or_quarantine;
use crate::ports::KvStore;
use crate::{Error, Result};

/// Reads and decodes one JSON value. `None` if the key is absent.
pub async fn get_json<K: KvStore, T: DeserializeOwned>(kv: &K, key: &str) -> Result<Option<T>> {
    match kv.get(key).await? {
        None => Ok(None),
        Some(bytes) => {
            serde_json::from_slice(&bytes).map(Some).map_err(|e| Error::storage(format!("corrupt value at {key}: {e}")))
        }
    }
}

/// Encodes and writes one JSON value. Replaces an existing value.
pub async fn put_json<K: KvStore, T: Serialize>(kv: &K, key: &str, value: &T) -> Result<()> {
    let bytes = serde_json::to_vec(value).map_err(Error::storage)?;
    kv.put(key, bytes).await
}

/// Deletes one key. Absent keys are not an error.
pub async fn delete_key<K: KvStore>(kv: &K, key: &str) -> Result<()> {
    kv.delete(key).await
}

/// Reads every value under `prefix` that decodes, in ascending key order.
///
/// A value that does not decode is skipped and set aside (see
/// [`super::quarantine`]): one bad record hides none of the others. A
/// store failure still fails the list.
pub async fn list_json<K: KvStore, T: DeserializeOwned>(kv: &K, prefix: &str) -> Result<Vec<(String, T)>> {
    Ok(scan_json(kv, prefix).await?.readable)
}

/// The records under one prefix, split by whether they decode.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Scan<T> {
    /// The records that decode, in ascending key order.
    pub readable: Vec<(String, T)>,
    /// The keys of the records that do not, set aside, in ascending order.
    pub unreadable: Vec<String>,
}

/// [`list_json`], and the keys of the records it skipped.
pub async fn scan_json<K: KvStore, T: DeserializeOwned>(kv: &K, prefix: &str) -> Result<Scan<T>> {
    let keys = kv.list_keys(prefix).await?;
    let mut scan = Scan { readable: Vec::with_capacity(keys.len()), unreadable: Vec::new() };
    for key in keys {
        // A key can disappear between list and get. Skip it.
        let Some(bytes) = kv.get(&key).await? else { continue };
        match decode_or_quarantine(kv, &key, &bytes).await {
            Some(value) => scan.readable.push((key, value)),
            None => scan.unreadable.push(key),
        }
    }
    Ok(scan)
}

/// Deletes every key under `prefix`. Returns the number of deleted keys.
pub async fn delete_prefix<K: KvStore>(kv: &K, prefix: &str) -> Result<usize> {
    let keys = kv.list_keys(prefix).await?;
    for key in &keys {
        kv.delete(key).await?;
    }
    Ok(keys.len())
}

/// Reads a raw UTF-8 string value.
pub async fn get_string<K: KvStore>(kv: &K, key: &str) -> Result<Option<String>> {
    match kv.get(key).await? {
        None => Ok(None),
        Some(bytes) => {
            String::from_utf8(bytes).map(Some).map_err(|e| Error::storage(format!("non utf-8 value at {key}: {e}")))
        }
    }
}

/// Writes a raw UTF-8 string value.
pub async fn put_string<K: KvStore>(kv: &K, key: &str, value: &str) -> Result<()> {
    kv.put(key, value.as_bytes().to_vec()).await
}

/// Allocates the next id of an auto-increment sequence stored at `seq_key`.
///
/// Ids start at 1 and never repeat, like SQLite `AUTOINCREMENT`.
pub async fn next_id<K: KvStore>(kv: &K, seq_key: &str) -> Result<i64> {
    let current: i64 = get_json(kv, seq_key).await?.unwrap_or(0);
    let next = current + 1;
    put_json(kv, seq_key, &next).await?;
    Ok(next)
}

/// Raises the sequence at `seq_key` to at least `id`. Never lowers it.
///
/// Imports call it after writing a row with a fixed id, so the next
/// [`next_id`] never reuses an imported id.
pub async fn bump_seq<K: KvStore>(kv: &K, seq_key: &str, id: i64) -> Result<()> {
    let current: i64 = get_json(kv, seq_key).await?.unwrap_or(0);
    if id > current {
        put_json(kv, seq_key, &id).await?;
    }
    Ok(())
}

/// Key for a row id. Zero padding keeps ascending key order equal to id order.
pub fn id_key(prefix: &str, id: i64) -> String {
    format!("{prefix}{id:020}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{block_on, MemoryKv};

    #[test]
    fn roundtrip_list_and_delete_prefix() {
        block_on(async {
            let kv = MemoryKv::new();
            put_json(&kv, "a/2", &2u32).await.unwrap();
            put_json(&kv, "a/1", &1u32).await.unwrap();
            put_json(&kv, "b/1", &9u32).await.unwrap();
            let all: Vec<(String, u32)> = list_json(&kv, "a/").await.unwrap();
            assert_eq!(all, vec![("a/1".into(), 1), ("a/2".into(), 2)]);
            assert_eq!(delete_prefix(&kv, "a/").await.unwrap(), 2);
            assert_eq!(kv.len(), 1);
        });
    }

    #[test]
    fn corrupt_value_is_storage_error() {
        block_on(async {
            let kv = MemoryKv::new();
            kv.put("x", b"{not json".to_vec()).await.unwrap();
            let r: Result<Option<u32>> = get_json(&kv, "x").await;
            assert!(matches!(r, Err(Error::Storage(_))));
        });
    }

    #[test]
    fn a_corrupt_value_is_skipped_by_the_list_and_set_aside() {
        block_on(async {
            let kv = MemoryKv::new();
            put_json(&kv, "a/1", &1u32).await.unwrap();
            kv.put("a/2", b"{not json".to_vec()).await.unwrap();
            put_json(&kv, "a/3", &3u32).await.unwrap();

            let scan: Scan<u32> = scan_json(&kv, "a/").await.unwrap();
            assert_eq!(scan.readable, vec![("a/1".into(), 1), ("a/3".into(), 3)]);
            assert_eq!(scan.unreadable, ["a/2"]);
            let all: Vec<(String, u32)> = list_json(&kv, "a/").await.unwrap();
            assert_eq!(all.len(), 2);

            assert_eq!(kv.get("a/2").await.unwrap().unwrap(), b"{not json", "the record stays");
            let copies = crate::store::quarantine::quarantined(&kv).await.unwrap();
            assert_eq!(copies.iter().map(|c| c.key.as_str()).collect::<Vec<_>>(), ["a/2"]);
        });
    }

    #[test]
    fn sequence_is_monotonic() {
        block_on(async {
            let kv = MemoryKv::new();
            assert_eq!(next_id(&kv, "seq").await.unwrap(), 1);
            assert_eq!(next_id(&kv, "seq").await.unwrap(), 2);
            assert!(id_key("p/", 2) < id_key("p/", 10));
        });
    }
}
