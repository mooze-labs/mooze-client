//! Native implementations of the mooze-core ports.
//!
//! - [`FileKv`]: one file per key in a directory.
//! - [`SystemClock`]: the operating system clock.
//! - [`TokioSpawner`]: runs blocking Electrum calls on tokio's blocking pool.
//! - [`TokioTaskSpawner`], [`TokioTimer`]: the facade task ports over tokio.
//! - [`NativePlatform`]: the port bundle `mooze_app::App` runs on here.
//! - [`runtime`]: the tokio runtime that drives every core future. reqwest
//!   and the Electrum spawner need a tokio context, which the
//!   flutter_rust_bridge executor does not provide.

use std::collections::HashMap;
use std::future::{ready, Future};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

use mooze_app::Platform;
use mooze_core::ports::{BlockingSpawner, Clock, KvStore, MaybeSend, ReqwestHttpClient, Spawner, TaskFuture, Timer};
use mooze_core::{Error, Result};

use crate::api::types::{CoreError, CoreErrorKind};
use crate::secure_store::LateSecureStore;
use crate::ws::TungsteniteConnector;

/// Tokio runtime shared by every bridge call.
pub fn runtime() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(2)
            .thread_name("mooze-core")
            .enable_all()
            .build()
            .expect("tokio runtime")
    })
}

/// Runs `fut` on the shared runtime and waits for it from any executor.
/// Maps the facade or core error to the bridge error.
pub async fn on_runtime<T, E, F>(fut: F) -> std::result::Result<T, CoreError>
where
    T: Send + 'static,
    E: Into<CoreError> + Send + 'static,
    F: Future<Output = std::result::Result<T, E>> + Send + 'static,
{
    runtime()
        .spawn(fut)
        .await
        .map_err(|e| CoreError { kind: CoreErrorKind::Other, message: format!("core task failed: {e}") })?
        .map_err(Into::into)
}

/// Installs ring as the process-wide rustls crypto provider.
///
/// The dependency tree compiles both rustls backends (ring and aws-lc).
/// rustls then cannot pick a default, and a TLS client built without an
/// explicit provider panics. Call this before any TLS use. Later calls,
/// and calls after another provider was installed, do nothing.
pub fn install_crypto_provider() {
    let _ = rustls::crypto::ring::default_provider().install_default();
}

/// [`BlockingSpawner`] over tokio's blocking thread pool.
#[derive(Debug, Clone, Copy, Default)]
pub struct TokioSpawner;

impl BlockingSpawner for TokioSpawner {
    fn spawn_blocking(&self, task: Box<dyn FnOnce() + Send + 'static>) {
        runtime().spawn_blocking(task);
    }
}

/// [`Spawner`] over the shared tokio runtime.
#[derive(Debug, Clone, Copy, Default)]
pub struct TokioTaskSpawner;

impl Spawner for TokioTaskSpawner {
    fn spawn(&self, task: TaskFuture<'static, ()>) {
        runtime().spawn(task);
    }
}

/// [`Timer`] over tokio time. Enters the shared runtime, so it works from
/// any executor.
#[derive(Debug, Clone, Copy, Default)]
pub struct TokioTimer;

impl Timer for TokioTimer {
    fn sleep(&self, ms: u64) -> TaskFuture<'static, ()> {
        if ms == 0 {
            // The port contract: a zero sleep yields once to other tasks.
            // A zero tokio sleep waits on the timer driver instead.
            return Box::pin(tokio::task::yield_now());
        }
        // `Sleep` binds to the runtime timer at creation, so the guard can
        // end before the await. The guard itself is not `Send`.
        let sleep = {
            let _guard = runtime().handle().enter();
            tokio::time::sleep(std::time::Duration::from_millis(ms))
        };
        Box::pin(sleep)
    }
}

/// Ports of the mobile host.
#[derive(Clone)]
pub struct NativePlatform {
    pub kv: FileKv,
    pub secure: LateSecureStore,
}

impl Platform for NativePlatform {
    type Kv = FileKv;
    type Secure = LateSecureStore;
    type Http = ReqwestHttpClient;
    type Ws = TungsteniteConnector;
    type Clock = SystemClock;

    fn kv(&self) -> FileKv {
        self.kv.clone()
    }
    fn secure(&self) -> LateSecureStore {
        self.secure.clone()
    }
    // The default client bounds every request: 10 s to connect, 30 s in all.
    fn http(&self) -> ReqwestHttpClient {
        ReqwestHttpClient::default()
    }
    fn ws(&self) -> TungsteniteConnector {
        TungsteniteConnector
    }
    fn clock(&self) -> SystemClock {
        SystemClock
    }
    fn spawner(&self) -> Arc<dyn Spawner> {
        Arc::new(TokioTaskSpawner)
    }
    fn timer(&self) -> Arc<dyn Timer> {
        Arc::new(TokioTimer)
    }
    fn blocking(&self) -> Option<Arc<dyn BlockingSpawner>> {
        Some(Arc::new(TokioSpawner))
    }
}

/// [`Clock`] over the operating system clock.
#[derive(Debug, Clone, Copy, Default)]
pub struct SystemClock;

impl Clock for SystemClock {
    fn now_ms(&self) -> u64 {
        SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
    }
}

/// [`KvStore`] that keeps one file per key in a directory.
///
/// File names are the keys with every byte outside `[A-Za-z0-9._-]`
/// written as `%XX`, so `/` in keys never creates subdirectories.
/// Writes go to a temporary file first, then a rename replaces the old
/// file. A crash therefore leaves either the old or the new value.
///
/// Every write has a temporary file of its own, and the writes and
/// deletes of one key wait for each other. Concurrent writes to a key
/// therefore never mix their bytes nor fail on each other's rename: the
/// last one wins, whole.
#[derive(Debug, Clone)]
pub struct FileKv {
    dir: Arc<PathBuf>,
    locks: Arc<KeyLocks>,
}

/// Longest file name most file systems accept.
const MAX_FILE_NAME: usize = 255;
/// Suffix of temporary files. Never a valid encoded key, because `~` is encoded.
const TMP_SUFFIX: &str = "~tmp";

/// Number of the next temporary file of this process.
static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// The start of this process's temporary file names: `~<pid>-`.
fn tmp_prefix() -> String {
    format!("~{}-", std::process::id())
}

/// A temporary file name no other write uses: `~<pid>-<n>~tmp`. It does
/// not depend on the key, so the longest key still fits.
fn tmp_name() -> String {
    format!("{}{:x}{TMP_SUFFIX}", tmp_prefix(), TMP_SEQ.fetch_add(1, Ordering::Relaxed))
}

/// One async mutex per key that a write or a delete holds or waits for.
/// An entry goes away with its last user.
#[derive(Debug, Default)]
struct KeyLocks(Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>);

impl KeyLocks {
    fn acquire(&self, key: &str) -> Arc<tokio::sync::Mutex<()>> {
        let mut map = self.0.lock().unwrap_or_else(|e| e.into_inner());
        map.entry(key.to_owned()).or_default().clone()
    }

    /// Call once the guard is dropped.
    fn release(&self, key: &str, lock: Arc<tokio::sync::Mutex<()>>) {
        let mut map = self.0.lock().unwrap_or_else(|e| e.into_inner());
        // Only the map and `lock` hold it, so nobody waits. Clones are made
        // under the map lock only: the count cannot grow meanwhile.
        if Arc::strong_count(&lock) == 2 {
            map.remove(key);
        }
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).len()
    }
}

/// Deletes the temporary files a crashed run left behind: every one that
/// is not this process's. Best effort.
fn remove_stale_tmp_files(dir: &Path) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    let own = tmp_prefix();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if name.ends_with(TMP_SUFFIX) && !name.starts_with(&own) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

impl FileKv {
    /// Store in `dir`. Creates the directory if needed, and deletes the
    /// temporary files of earlier runs.
    pub fn open(dir: impl Into<PathBuf>) -> Result<Self> {
        let dir = dir.into();
        std::fs::create_dir_all(&dir).map_err(|e| Error::storage(format!("create {}: {e}", dir.display())))?;
        remove_stale_tmp_files(&dir);
        Ok(Self { dir: Arc::new(dir), locks: Arc::default() })
    }

    /// Runs `op` while holding the lock of `key`.
    async fn with_key_lock<T>(&self, key: &str, op: impl FnOnce() -> T) -> T {
        let lock = self.locks.acquire(key);
        let out = {
            let _guard = lock.lock().await;
            op()
        };
        self.locks.release(key, lock);
        out
    }

    /// Directory of the store.
    pub fn dir(&self) -> &Path {
        &self.dir
    }

    fn path(&self, key: &str) -> Result<PathBuf> {
        let name = encode_key(key);
        if name.is_empty() || name.len() > MAX_FILE_NAME - TMP_SUFFIX.len() {
            return Err(Error::storage(format!("key length {} not supported", key.len())));
        }
        Ok(self.dir.join(name))
    }

    fn get_sync(&self, key: &str) -> Result<Option<Vec<u8>>> {
        match std::fs::read(self.path(key)?) {
            Ok(bytes) => Ok(Some(bytes)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(Error::storage(format!("read {key}: {e}"))),
        }
    }

    fn put_sync(&self, key: &str, value: &[u8]) -> Result<()> {
        let path = self.path(key)?;
        let tmp = self.dir.join(tmp_name());
        let write = || -> std::io::Result<()> {
            let mut f = std::fs::File::create(&tmp)?;
            f.write_all(value)?;
            f.sync_all()?;
            std::fs::rename(&tmp, &path)
        };
        write().map_err(|e| {
            // No other write uses this name.
            let _ = std::fs::remove_file(&tmp);
            Error::storage(format!("write {key}: {e}"))
        })
    }

    fn delete_sync(&self, key: &str) -> Result<()> {
        match std::fs::remove_file(self.path(key)?) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(e) => Err(Error::storage(format!("delete {key}: {e}"))),
        }
    }

    fn list_sync(&self, prefix: &str) -> Result<Vec<String>> {
        let entries = std::fs::read_dir(self.dir.as_ref()).map_err(|e| Error::storage(format!("list: {e}")))?;
        let mut keys = Vec::new();
        for entry in entries {
            let entry = entry.map_err(|e| Error::storage(format!("list: {e}")))?;
            let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
                continue;
            };
            if name.ends_with(TMP_SUFFIX) {
                continue;
            }
            if let Some(key) = decode_key(&name) {
                if key.starts_with(prefix) {
                    keys.push(key);
                }
            }
        }
        keys.sort();
        Ok(keys)
    }
}

// The file operations are small and fast, so they run inline. The Electrum
// calls, which can block for seconds, go through `TokioSpawner` instead.
// A read needs no lock: the rename swaps the whole file at once.
impl KvStore for FileKv {
    fn get(&self, key: &str) -> impl Future<Output = Result<Option<Vec<u8>>>> + MaybeSend {
        ready(self.get_sync(key))
    }

    fn put(&self, key: &str, value: Vec<u8>) -> impl Future<Output = Result<()>> + MaybeSend {
        let (this, key) = (self.clone(), key.to_owned());
        async move { this.with_key_lock(&key, || this.put_sync(&key, &value)).await }
    }

    fn delete(&self, key: &str) -> impl Future<Output = Result<()>> + MaybeSend {
        let (this, key) = (self.clone(), key.to_owned());
        async move { this.with_key_lock(&key, || this.delete_sync(&key)).await }
    }

    fn list_keys(&self, prefix: &str) -> impl Future<Output = Result<Vec<String>>> + MaybeSend {
        ready(self.list_sync(prefix))
    }
}

fn is_plain(b: u8) -> bool {
    b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-')
}

/// Encodes a key as a file name.
fn encode_key(key: &str) -> String {
    let mut out = String::with_capacity(key.len());
    for &b in key.as_bytes() {
        if is_plain(b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    // "." and ".." are not usable file names.
    if out == "." || out == ".." {
        out = out.replace('.', "%2E");
    }
    out
}

/// Decodes a file name. `None` for names this store did not write.
fn decode_key(name: &str) -> Option<String> {
    let bytes = name.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' => {
                let hex = name.get(i + 1..i + 3)?;
                out.push(u8::from_str_radix(hex, 16).ok()?);
                i += 3;
            }
            b if is_plain(b) => {
                out.push(b);
                i += 1;
            }
            _ => return None,
        }
    }
    String::from_utf8(out).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("mooze-ffi-test-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn key_encoding_roundtrip() {
        for key in ["tx/liquid/abc", "prefs/favorite_assets", "a b%c", "ç/ü", ".", "..", "mnemonic_mainWallet"] {
            let name = encode_key(key);
            assert!(!name.contains('/'), "{name}");
            assert_eq!(decode_key(&name).as_deref(), Some(key));
        }
        assert_eq!(decode_key("bad~name"), None);
    }

    #[test]
    fn file_kv_matches_the_kv_contract() {
        let kv = FileKv::open(temp_dir("contract")).unwrap();
        runtime().block_on(async {
            assert_eq!(kv.get("a/1").await.unwrap(), None);
            kv.put("a/1", b"x".to_vec()).await.unwrap();
            kv.put("a/2", b"y".to_vec()).await.unwrap();
            kv.put("b/1", b"z".to_vec()).await.unwrap();
            kv.put("a/1", b"x2".to_vec()).await.unwrap();
            assert_eq!(kv.get("a/1").await.unwrap(), Some(b"x2".to_vec()));
            assert_eq!(kv.list_keys("a/").await.unwrap(), vec!["a/1", "a/2"]);
            kv.delete("a/1").await.unwrap();
            kv.delete("a/1").await.unwrap();
            assert_eq!(kv.list_keys("").await.unwrap(), vec!["a/2", "b/1"]);
        });
    }

    #[test]
    fn leftover_temp_files_are_ignored() {
        let dir = temp_dir("tmp");
        std::fs::write(dir.join(format!("k{TMP_SUFFIX}")), b"partial").unwrap();
        let kv = FileKv::open(&dir).unwrap();
        assert!(runtime().block_on(kv.list_keys("")).unwrap().is_empty());
    }

    /// An empty directory for one test, whatever an earlier run left.
    fn fresh_dir(name: &str) -> PathBuf {
        let d = temp_dir(name);
        std::fs::remove_dir_all(&d).unwrap();
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn file_names(dir: &Path) -> Vec<String> {
        let mut names: Vec<String> =
            std::fs::read_dir(dir).unwrap().map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        names
    }

    /// 100 threads write a different value to `key` at once, through the
    /// stores in `kvs` in turn. Returns the values. Large values widen the
    /// window in which two writes overlap.
    fn race(kvs: &[FileKv], key: &'static str) -> Vec<Vec<u8>> {
        const WRITERS: usize = 100;
        let value = |i: usize| vec![i as u8; 256 * 1024];
        let start = Arc::new(std::sync::Barrier::new(WRITERS));
        let writers: Vec<_> = (0..WRITERS)
            .map(|i| {
                let (kv, start) = (kvs[i % kvs.len()].clone(), start.clone());
                std::thread::spawn(move || {
                    start.wait();
                    runtime().block_on(kv.put(key, value(i)))
                })
            })
            .collect();
        for writer in writers {
            writer.join().unwrap().unwrap();
        }
        (0..WRITERS).map(value).collect()
    }

    #[test]
    fn concurrent_writes_to_one_key_leave_one_whole_value_and_no_temp_file() {
        let dir = fresh_dir("race");
        let kv = FileKv::open(&dir).unwrap();
        let written = race(std::slice::from_ref(&kv), "k");
        let stored = runtime().block_on(kv.get("k")).unwrap().unwrap();
        assert!(written.contains(&stored), "the stored value mixes writes");
        assert_eq!(file_names(&dir), ["k"]);
        assert_eq!(kv.locks.len(), 0, "every key lock is released");
    }

    #[test]
    fn two_stores_over_one_directory_never_share_a_temp_file() {
        // Separate stores do not share their key locks: only the temporary
        // names keep their writes apart.
        let dir = fresh_dir("race-two");
        let (a, b) = (FileKv::open(&dir).unwrap(), FileKv::open(&dir).unwrap());
        let written = race(&[a.clone(), b], "k");
        assert!(written.contains(&runtime().block_on(a.get("k")).unwrap().unwrap()));
        assert_eq!(file_names(&dir), ["k"]);
    }

    #[test]
    fn writes_and_deletes_of_a_key_wait_for_its_lock() {
        let kv = FileKv::open(fresh_dir("lock")).unwrap();
        let lock = kv.locks.acquire("k");
        let wait = || std::thread::sleep(std::time::Duration::from_millis(200));

        let held = runtime().block_on(lock.lock());
        let put = std::thread::spawn({
            let kv = kv.clone();
            move || runtime().block_on(kv.put("k", b"v".to_vec()))
        });
        wait();
        assert_eq!(runtime().block_on(kv.get("k")).unwrap(), None, "the write waits");
        drop(held);
        put.join().unwrap().unwrap();
        assert_eq!(runtime().block_on(kv.get("k")).unwrap(), Some(b"v".to_vec()));

        let held = runtime().block_on(lock.lock());
        let delete = std::thread::spawn({
            let kv = kv.clone();
            move || runtime().block_on(kv.delete("k"))
        });
        wait();
        assert_eq!(runtime().block_on(kv.get("k")).unwrap(), Some(b"v".to_vec()), "the delete waits");
        drop(held);
        delete.join().unwrap().unwrap();
        assert_eq!(runtime().block_on(kv.get("k")).unwrap(), None);

        // Other keys never wait for it.
        let _held = runtime().block_on(lock.lock());
        runtime().block_on(kv.put("other", b"w".to_vec())).unwrap();
    }

    #[test]
    fn every_write_gets_its_own_temp_name() {
        let (a, b) = (tmp_name(), tmp_name());
        assert_ne!(a, b);
        for name in [&a, &b] {
            assert!(name.starts_with(&tmp_prefix()) && name.ends_with(TMP_SUFFIX), "{name}");
            assert_eq!(decode_key(name), None, "{name} must never read as a key");
        }
    }

    #[test]
    fn a_failed_write_leaves_no_temp_file() {
        let dir = fresh_dir("fail");
        // A directory where the file of the key goes: the rename fails.
        std::fs::create_dir_all(dir.join("k").join("child")).unwrap();
        let kv = FileKv::open(&dir).unwrap();
        assert!(runtime().block_on(kv.put("k", b"v".to_vec())).is_err());
        assert_eq!(file_names(&dir), ["k"]);
    }

    #[test]
    fn open_removes_the_temp_files_of_other_runs_only() {
        let dir = fresh_dir("stale");
        let own = format!("{}7{TMP_SUFFIX}", tmp_prefix());
        for name in ["k", "k~tmp", "~1-0~tmp", own.as_str()] {
            std::fs::write(dir.join(name), b"x").unwrap();
        }
        FileKv::open(&dir).unwrap();
        assert_eq!(file_names(&dir), ["k".to_owned(), own]);
    }

    #[test]
    fn spawner_runs_blocking_work() {
        let v = runtime().block_on(mooze_core::ports::run_blocking(&TokioSpawner, || 40 + 2)).unwrap();
        assert_eq!(v, 42);
    }

    #[test]
    fn zero_sleep_yields_to_other_tasks() {
        use mooze_core::ports::Timer;
        // A yield is one `Pending` that wakes itself, then `Ready`. A zero
        // tokio sleep fires at registration and never gives other tasks a turn.
        let _guard = runtime().enter();
        let mut sleep = TokioTimer.sleep(0);
        let waker = futures::task::noop_waker();
        let mut cx = std::task::Context::from_waker(&waker);
        assert!(sleep.as_mut().poll(&mut cx).is_pending(), "sleep(0) must yield once");
        assert!(sleep.as_mut().poll(&mut cx).is_ready(), "sleep(0) must complete after the yield");
    }

    #[test]
    fn system_clock_is_after_2025() {
        assert!(SystemClock.now_ms() > 1_735_689_600_000);
    }

    // ───────────────────────────── HTTP timeouts

    use mooze_core::ports::{HttpClient, HttpRequest, DEFAULT_CONNECT_TIMEOUT_MS, DEFAULT_REQUEST_TIMEOUT_MS};
    use std::io::Read;
    use std::time::{Duration, Instant};

    /// Base URL of a server that reads each request and never answers nor
    /// closes. With `head`, it sends that status line and headers first, so
    /// only the body stalls.
    fn stalled_server(head: Option<&'static str>) -> String {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        std::thread::spawn(move || {
            let mut held = Vec::new();
            for mut stream in listener.incoming().flatten() {
                let _ = stream.read(&mut [0u8; 4096]);
                if let Some(head) = head {
                    let _ = stream.write_all(head.as_bytes());
                }
                held.push(stream);
            }
        });
        format!("http://{addr}")
    }

    fn send(client: &ReqwestHttpClient, request: HttpRequest) -> (Result<mooze_core::ports::HttpResponse>, Duration) {
        let started = Instant::now();
        let result = runtime().block_on(client.send(request));
        (result, started.elapsed())
    }

    /// The HTTP client the app gets from the platform.
    fn platform_http() -> ReqwestHttpClient {
        NativePlatform { kv: FileKv::open(temp_dir("http")).unwrap(), secure: LateSecureStore::default() }.http()
    }

    #[test]
    fn the_platform_http_client_bounds_the_connection_and_the_request() {
        let http = platform_http();
        assert_eq!(http.connect_timeout_ms(), Some(DEFAULT_CONNECT_TIMEOUT_MS));
        assert_eq!(http.request_timeout_ms(), Some(DEFAULT_REQUEST_TIMEOUT_MS));
        assert_eq!((DEFAULT_CONNECT_TIMEOUT_MS, DEFAULT_REQUEST_TIMEOUT_MS), (10_000, 30_000));
    }

    #[test]
    fn a_stalled_server_ends_with_a_timeout_at_the_client_limit() {
        // The default client with a shorter request limit, so the test does
        // not wait 30 s; `the_default_client_gives_up_after_30_s` waits.
        let url = stalled_server(None);
        let client = ReqwestHttpClient::with_timeouts(DEFAULT_CONNECT_TIMEOUT_MS, 300);
        let (result, elapsed) = send(&client, HttpRequest::get(format!("{url}/v2/transactions")));
        assert!(matches!(result, Err(Error::Timeout(_))), "{result:?}");
        assert!(elapsed >= Duration::from_millis(300) && elapsed < Duration::from_secs(5), "{elapsed:?}");
    }

    #[test]
    fn a_request_limit_overrides_the_client_limit() {
        let url = stalled_server(None);
        let (result, elapsed) = send(&platform_http(), HttpRequest::get(url).timeout_ms(300));
        assert!(matches!(result, Err(Error::Timeout(_))), "{result:?}");
        assert!(elapsed < Duration::from_secs(5), "{elapsed:?}");
    }

    #[test]
    fn a_body_that_stalls_after_the_status_is_a_timeout_too() {
        let url = stalled_server(Some("HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n"));
        let client = ReqwestHttpClient::with_timeouts(DEFAULT_CONNECT_TIMEOUT_MS, 300);
        let (result, elapsed) = send(&client, HttpRequest::get(url));
        assert!(matches!(result, Err(Error::Timeout(_))), "{result:?}");
        assert!(elapsed < Duration::from_secs(5), "{elapsed:?}");
    }

    #[test]
    fn a_refused_connection_stays_a_network_error() {
        let addr = std::net::TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
        let (result, _) = send(&platform_http(), HttpRequest::get(format!("http://{addr}")));
        assert!(matches!(result, Err(Error::Network(_))), "{result:?}");
    }

    /// Waits the real 30 s. Run it with `cargo test -- --ignored`.
    #[test]
    #[ignore = "waits the full 30 s default"]
    fn the_default_client_gives_up_after_30_s() {
        let url = stalled_server(None);
        let (result, elapsed) = send(&platform_http(), HttpRequest::get(url));
        assert!(matches!(result, Err(Error::Timeout(_))), "{result:?}");
        assert!(elapsed >= Duration::from_secs(29) && elapsed < Duration::from_secs(31), "{elapsed:?}");
    }
}
