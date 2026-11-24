//! Key material in memory: the mnemonic and the private descriptors.
//!
//! [`SecretString`] zeroes its whole buffer on drop and never shows its
//! content. It reaches only its own buffer: copies made by callers
//! (`to_string`, `format!`) or inside libraries (BIP39 parsing, BDK, LWK,
//! the FFI codec, the platform secure store) are out of its reach.

use std::fmt;
use std::ops::Deref;
use std::sync::atomic::{compiler_fence, Ordering};

/// UTF-8 secret, zeroed on drop. No `Display`, no `Serialize`, and no
/// `DerefMut`: it never grows, so no reallocation frees a copy unzeroed.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct SecretString(String);

impl SecretString {
    /// Formats `args` twice: once to measure it, once into a buffer of that
    /// size, which therefore never grows.
    pub fn from_fmt(args: fmt::Arguments<'_>) -> Self {
        struct Len(usize);
        impl fmt::Write for Len {
            fn write_str(&mut self, s: &str) -> fmt::Result {
                self.0 += s.len();
                Ok(())
            }
        }
        let mut len = Len(0);
        fmt::write(&mut len, args).expect("a Display implementation returned an error");
        let mut out = Self(String::with_capacity(len.0));
        fmt::write(&mut out.0, args).expect("a Display implementation returned an error");
        out
    }

    /// Size of the buffer, which drop zeroes in full.
    #[cfg(test)]
    pub(crate) fn capacity(&self) -> usize {
        self.0.capacity()
    }
}

impl From<String> for SecretString {
    /// Takes the buffer as is, without a copy.
    fn from(s: String) -> Self {
        Self(s)
    }
}

impl From<&str> for SecretString {
    fn from(s: &str) -> Self {
        Self(s.to_owned())
    }
}

impl Deref for SecretString {
    type Target = str;
    fn deref(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for SecretString {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("SecretString(<redacted>)")
    }
}

impl Drop for SecretString {
    fn drop(&mut self) {
        // The capacity, not the length: bytes past the length can still
        // hold a longer earlier content.
        let len = self.0.capacity();
        // SAFETY: the buffer holds `capacity` bytes, and zeros are UTF-8.
        unsafe { zero(self.0.as_mut_ptr(), len) }
    }
}

/// Zeroes key material in a byte array (seed, entropy).
pub(crate) fn wipe(bytes: &mut [u8]) {
    // SAFETY: the slice is valid for writes of its length.
    unsafe { zero(bytes.as_mut_ptr(), bytes.len()) }
}

/// Writes `len` zeros at `ptr`. Volatile writes and the fence keep the
/// compiler from dropping stores to memory that is freed right after.
unsafe fn zero(ptr: *mut u8, len: usize) {
    for i in 0..len {
        ptr.add(i).write_volatile(0);
    }
    compiler_fence(Ordering::SeqCst);
}

/// `true` if `$t` implements `$trait`, as a constant, so a `const`
/// assertion checks it at build time. The inherent constant applies only
/// when the bound holds; otherwise the blanket trait's `false` does.
macro_rules! implements {
    ($t:ty: $trait:path) => {{
        #[allow(dead_code)]
        trait No {
            const YES: bool = false;
        }
        impl<T: ?Sized> No for T {}
        struct Probe<T: ?Sized>(core::marker::PhantomData<T>);
        #[allow(dead_code)]
        impl<T: ?Sized + $trait> Probe<T> {
            const YES: bool = true;
        }
        <Probe<$t>>::YES
    }};
}
pub(crate) use implements;

const _: () = assert!(!implements!(SecretString: fmt::Display) && !implements!(SecretString: serde::Serialize));

#[cfg(test)]
mod tests {
    use std::alloc::{GlobalAlloc, Layout, System};
    use std::ptr::null_mut;
    use std::sync::atomic::{AtomicPtr, AtomicUsize, Ordering::SeqCst};
    use std::sync::Mutex;

    use super::*;

    /// The system allocator. When it frees the watched buffer, it first
    /// counts the bytes still nonzero.
    struct Inspecting;

    static WATCHED: AtomicPtr<u8> = AtomicPtr::new(null_mut());
    static NONZERO: AtomicUsize = AtomicUsize::new(usize::MAX);

    unsafe impl GlobalAlloc for Inspecting {
        unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
            System.alloc(layout)
        }
        unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
            if !WATCHED.load(SeqCst).is_null() && WATCHED.compare_exchange(ptr, null_mut(), SeqCst, SeqCst).is_ok() {
                NONZERO.store((0..layout.size()).filter(|&i| *ptr.add(i) != 0).count(), SeqCst);
            }
            System.dealloc(ptr, layout)
        }
    }

    #[global_allocator]
    static ALLOCATOR: Inspecting = Inspecting;

    /// Drops `value`, which owns `buffer`, and counts the bytes of `buffer`
    /// left nonzero when it was freed.
    fn nonzero_after_drop<T>(value: T, buffer: *const u8) -> usize {
        static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
        NONZERO.store(usize::MAX, SeqCst);
        WATCHED.store(buffer.cast_mut(), SeqCst);
        drop(value);
        NONZERO.load(SeqCst)
    }

    #[test]
    fn drop_zeroes_the_whole_buffer_before_it_is_freed() {
        // Words up to the last byte of the buffer, then cut: past the
        // length, the buffer still holds them.
        let mut words = "abandon ".repeat(8);
        assert_eq!(words.capacity(), words.len());
        words.truncate(7);
        let buffer = words.as_ptr();
        assert_eq!(nonzero_after_drop(SecretString::from(words), buffer), 0);

        // The same check sees what a plain string leaves behind.
        let plain = String::from("abandon about");
        let buffer = plain.as_ptr();
        assert!(nonzero_after_drop(plain, buffer) > 0);
    }

    #[test]
    fn buffers_have_their_final_size_from_the_start() {
        let s = SecretString::from_fmt(format_args!("{}/{}/{}", "abandon", 84, "about"));
        assert_eq!(&*s, "abandon/84/about");
        assert_eq!(s.capacity(), s.len());
        let copy = s.clone();
        assert_eq!(copy.capacity(), copy.len());
        assert_eq!(SecretString::from("about").capacity(), 5);
        // A taken string keeps its buffer.
        let owned = String::from("about");
        let buffer = owned.as_ptr();
        assert_eq!(SecretString::from(owned).as_ptr(), buffer);
    }

    #[test]
    fn the_content_never_shows() {
        let s = SecretString::from("abandon about");
        assert_eq!(format!("{s:?}"), "SecretString(<redacted>)");
        assert!(!implements!(SecretString: fmt::Display));
        assert!(!implements!(SecretString: serde::Serialize));
        // The probe sees an implementation that exists.
        assert!(implements!(String: fmt::Display) && implements!(String: serde::Serialize));
    }
}
