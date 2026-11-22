# 0001 · PIN hash, lockout and recovery

- **Status:** accepted
- **Date:** 2026-11-22

## Context

The app PIN is six digits, a million values. Until now:

- the app had two Dart implementations: one wrote the PIN, the other checked it;
- both stored a single salted SHA-256, which a stolen keychain backup gives up in seconds;
- the attempt counter lived in SharedPreferences and nothing read it, so guessing had no limit.

The Rust core also had two SHA-256 PIN stores, which nothing used.

## Decision

1. **One `PinService` in Dart** creates, checks and changes the PIN, and keeps the authorization of a PIN write (an initial setup only while no PIN exists, a change only with a one-time token). Every PIN path goes through it. The dead Dart and Rust implementations are gone.
2. **The hash runs in Rust, through the bridge, off the UI thread.** It is scrypt with `ln=14, r=8, p=5` (16 MiB). OWASP lists that row as equivalent to Argon2id with 19 MiB and two passes. scrypt 0.11.0 (RustCrypto) was already compiled into the app through `lwk_wollet → age`, so no new code entered the build. It is now a direct, exactly pinned dependency of `mooze-core`, and `cargo deny` passes.
3. **Versioned text:** `v2$scrypt$ln=14,r=8,p=5$<salt>$<hash>`, compared in constant time. The parameters travel in the text, so a later raise still verifies older hashes, and the service rehashes after the next right PIN.
4. **Legacy hashes:** a v1 hash (SHA-256 hex plus `pinSalt`) still verifies in Dart, in constant time. The first right PIN rehashes it to v2 and deletes the salt. If the rehash fails, the v1 hash keeps working.
5. **The lockout lives in secure storage** as `pin_lockout = {failures, lockedUntilMs, lastSeenWallClockMs, hardLocked}`.

   | Wrong PINs in a row | Wait before the next check |
   |---|---|
   | 1–4 | none |
   | 5 | 30 s |
   | 6 | 1 min |
   | 7 | 5 min |
   | 8 | 15 min |
   | 9 | 1 h |
   | 10 or more | hard lock |

   - A check counts as a failure **before** the hash runs (write-ahead), so killing the app mid-check spends the attempt. If the count cannot be written, the check is not made.
   - While a wait holds, no PIN is hashed.
   - If the clock is set back behind the last time the service saw, the time left stays the same.
   - A damaged lockout record counts as a hard lock.
6. **A biometric or the device credential** (where the user allowed it) clears earlier wrong PINs, but never a hard lock. Under a hard lock, neither is offered.
7. **Hard-lock recovery takes the recovery phrase.** The typed words are compared with the stored mnemonic, after trimming and lower-casing, in constant time. A match:
   - clears the lockout;
   - authenticates the process;
   - opens the new-PIN screen with a one-time change token.

   The user then unlocks with the new PIN. A wrong phrase changes nothing. Nothing is ever wiped.

## Consequences

- An offline search of a stolen hash costs 16 MiB and the full scrypt work per guess. On the device, guessing stops at ten tries, after about an hour and 21 minutes of enforced waits.
- The PIN check needs the native library. `MoozeCoreBridge.ensureLibrary()` loads it without opening the core.
- **Still to measure:** the hash time on the lowest supported Android device and an older iPhone. The target is 250–500 ms. If it is slower, lower `p` in a new version tag; the rehash path moves existing users.
- Argon2id would need a new crate (`argon2` with `blake2`), which goes through supply-chain review. The version tag lets a later release switch with a transparent rehash.
