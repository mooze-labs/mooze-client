# 0003 · Crashes are captured on the device only

- **Status:** accepted
- **Date:** 2026-11-23

## Context

The mobile app had no `FlutterError.onError` and no `PlatformDispatcher.onError`. Crashes in production were invisible, and so were the failures of boot, sync and wallet deletion: the orchestrators logged them as structured records to the console only, and the console is off in release.

PostHog is on the app, but only for opt-in product analytics. Its error tracking is off (`posthog_sink.dart`), and an error text may quote an address, an amount, a txid or worse.

## Decision

1. **Dart errors.** `CrashCapture` (`lib/shared/diagnostics/crash_capture.dart`) is installed first in `main`. It records:
   - Flutter errors (build, layout, paint, gestures) as critical entries, and silent ones as warnings;
   - errors no zone caught, as critical entries.

   The previous handlers still run. In release an error no zone caught counts as handled, so the engine does not print it to the device console. Rust panics reach Dart as exceptions through flutter_rust_bridge, so they are recorded here too.
2. **Crashes Dart cannot see.** A signal in native code, an ANR or a kill by the watchdog ends the process before Dart runs. The platforms report them on a later launch, with no new dependency:
   - Android 11 and later: the exit records of `ActivityManager.getHistoricalProcessExitReasons` (`CrashReportBridge.kt`). Only crashes, ANRs and failures to start count; a kill for memory does not.
   - iOS: MetricKit's crash diagnostics (`CrashReports` in `AppDelegate.swift`), held in memory until Dart takes them.

   `NativeCrashReports` asks for them after the first frame and each time the app comes back. Each one becomes a critical entry with its kind, its time and the platform's short description. A cursor in the preferences, the time of the last crash kept, stops Android's records from being kept twice. It survives a wallet deletion, so the crashes of a deleted wallet do not come back.
3. **Redacted before it is kept.** The text of an uncaught error goes through `redactUntrustedText` (`log_redaction.dart`) before the logger sees it, and so does a platform's description:
   - addresses are shortened, as in the support export;
   - amounts, long hex (txids, keys, scripts), extended keys, WIF keys and runs of five or more BIP39 words are replaced.

   The stack keeps its first 60 lines. A run keeps at most 20 distinct errors, so that a widget failing on every frame cannot fill the database.
4. **Kept where the logs are kept.** The records go through `AppLoggerService.critical`, so they share the logger's storage:
   - its database and its log file in Application Support, out of the device backups;
   - its retention;
   - the wipe on wallet deletion;
   - the support export, which the user builds and shares.

   A record caught before the logger is wired waits in memory and is written once it is. The app wires the logger after its first frame.
5. **Structured records reach the export.** `loggerProvider` bridges its records into `AppLoggerService`: warnings and errors in release, every level in debug. Their error text is redacted like an uncaught error.
6. **No remote crash reporting in this version.** There is no crash SDK, no upload, and PostHog error tracking stays off. Support gets a crash only when the user shares an export.

## Why no opt-in crash reporting now

- **Privacy.** A crash is wallet context: the screen, the timing, what the user was doing. Redaction reduces what leaks; it cannot prove that nothing does. Logs and exports already stay on the device unless the user shares them, and crashes follow the same rule.
- **No dependency, no backend.** Crashlytics or Sentry would add a dependency with native code and a third party receiving data. The backend has no endpoint for crash reports, and it does not change in this version.
- **The export already covers support.** The user can send the export from the developer screen, and it now contains the crashes.

## Consequences

- A native crash shows its kind, time and codes, not its stack. The stack of a MetricKit diagnostic and an Android tombstone are left out: they are large, and reading them needs the app's symbols.
- On iOS, a crash that MetricKit delivers is lost if the app ends before Dart takes it. MetricKit does not deliver it twice.
- Android before 11 reports no native crash.
- A repeat of the same Dart error, or any error after the per-run limit, is not recorded again until the next launch.
- If opt-in crash reporting is wanted later, it needs:
  - a product decision and the consent text;
  - a backend endpoint, or a vendor and its review;
  - the same redaction, applied before upload;
  - a new ADR that supersedes this one.
