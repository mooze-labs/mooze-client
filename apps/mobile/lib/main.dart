import 'dart:async';

import 'package:mooze_mobile/shared/analytics/navigation_tracking.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:safe_device/safe_device.dart';
import 'package:safe_device/safe_device_config.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/env_guard.dart';
import 'package:mooze_mobile/app/lifecycle/app_foreground_observer.dart';
import 'package:mooze_mobile/app/network/test_network_banner.dart';
import 'package:mooze_mobile/app/network/test_network_guard.dart';
import 'package:mooze_mobile/app/session/previous_install.dart';
import 'package:mooze_mobile/app/session/widgets/native_privacy_cover_bridge.dart';
import 'package:mooze_mobile/app/session/widgets/session_lock_gate.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/theme_mode_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/visual_effects_provider.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/locale_provider.dart';
import 'package:mooze_mobile/features/splash/presentation/splash_look.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_theme.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_status_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/transaction_status_listener.dart';
import 'package:mooze_mobile/shared/user/widgets/level_change_listener.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/deep_links/external_link_interceptor.dart';
import 'package:mooze_mobile/shared/deep_links/payment_link_channel.dart';
import 'package:mooze_mobile/services/app_logger_service.dart'
    show AppLoggerService;
import 'package:mooze_mobile/services/providers/app_logger_provider.dart';
import 'package:mooze_mobile/shared/diagnostics/boot_tracer.dart';
import 'package:mooze_mobile/shared/diagnostics/crash_capture.dart';
import 'package:mooze_mobile/shared/diagnostics/native_crash_reports.dart';
import 'package:mooze_mobile/shared/logging/release_logging.dart';
import 'package:mooze_mobile/shared/platform/platform_warmup.dart';
import 'package:mooze_mobile/shared/storage/keychain_migration.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';

import 'routes.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/peg_follow_up_provider.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_dev_samples.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_preview.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/follow_up/cross_chain_follow_up_provider.dart';
import 'package:mooze_mobile/features/sync/data/sync_supervisor.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_outcome_listener.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/providers/restore/history_restore_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_outcome_listener.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/sync_retry.dart';

void main() async {
  silenceDebugPrintInRelease();
  // From here on, an error nobody catches is kept, redacted, in the app
  // logger. It waits in memory until the logger is wired below.
  CrashCapture.install(AppLoggerService());
  // A release build with a wrong server, network or debug define stops
  // here, before it reaches any server. A fit one goes on at once.
  final envRefused = EnvGuard(Env.current, AppLoggerService()).check();
  if (envRefused != null) return envRefused;
  BootTracer.start();
  WidgetsFlutterBinding.ensureInitialized();
  BootTracer.mark('main.bindings_ready');
  // A test network runs only in the test app, before it reads a secure
  // item: never on the Keychain and data of the production app. A mainnet
  // build asks nothing here.
  if (TestNetworkGuard(Env.current).check() case final networkCheck?) {
    if (await networkCheck case final problem?) {
      debugPrint('Env: $problem');
      runApp(TestNetworkRefusedApp(problem: problem));
      return;
    }
  }

  // Before runApp, so links opened from outside are captured as data and
  // never treated as router locations. The channel is how payment links
  // arrive (Flutter deep linking is off); the interceptor is the backstop.
  // Not awaited: the launch link is only read once home is reached.
  unawaited(PaymentLinkChannel.install());
  ExternalLinkInterceptor.install();

  // Clear any stale OS-level screenshot protection left by a previously leaked
  // session. The `no_screenshot` plugin persists `FLAG_SECURE` and re-applies
  // it on Activity attach (which has already happened by the time this Dart
  // entrypoint runs), so this reset deterministically wins and guarantees the
  // app starts with protection OFF. Fire-and-forget: it must not gate boot.
  ScreenSecurityController.instance.reset();
  BootTracer.mark('main.screen_security_reset');

  // The splash draws the art of the native launch screen from its first
  // frame, so the handover is unseen. Decoded while the preferences load.
  final splashArt = SplashArt.preload();

  // The move of the secure items to this-device-only Keychain options and
  // the reinstall check both read the preferences.
  final preferences = SharedPreferences.getInstance();
  // Every read of a secure item waits for the move, the prefetch below too.
  KeychainMigration.start(preferences, logger: AppLoggerService());

  // Kick off the iOS Keychain read for the wallet mnemonic now, before anything
  // awaits it, so the platform-channel round-trip overlaps with runApp and
  // provider setup instead of sitting on the critical path. Downstream
  // consumers await this single future rather than issuing their own reads.
  MnemonicPrefetch.start();
  BootTracer.mark('main.mnemonic_prefetch_started');

  // Filesystem warmup. Started here (cached as a Future inside
  // `PlatformWarmup`) so the iOS sandbox unlock overlaps with the rest of
  // boot. The wallet directory guard awaits the same Future.
  PlatformWarmup.start();
  BootTracer.mark('main.platform_warmup_started');

  // The mock-location check stays off: the Android manifest removes the
  // location permissions it needs.
  SafeDevice.init(SafeDeviceConfig(mockLocationCheckEnabled: false));
  BootTracer.mark('main.safe_device_init');
  final sharedPreferences = await preferences;
  BootTracer.mark('main.shared_prefs_ready');
  // Before anything writes the preferences: what they hold now tells a
  // reinstall from an update.
  await PreviousInstall(sharedPreferences).recordLaunch();
  await splashArt;
  BootTracer.mark('main.splash_art_ready');

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
        // Debug and profile only; see `crossChainPreviewEnabled`.
        if (crossChainPreviewEnabled) ...crossChainPreviewOverrides(),
      ],
      child: VisualEffectsHost(
        child: crossChainPreviewEnabled
            ? const CrossChainPreviewRibbon(
                child: AnalyticsNavigation(child: MyApp()),
              )
            // Debug and profile only; see `crossChainDemoProvider`.
            : crossChainDevSamplesEnabled
            ? const CrossChainDemoRibbon(
                child: AnalyticsNavigation(child: MyApp()),
              )
            : const AnalyticsNavigation(child: MyApp()),
      ),
    ),
  );
  BootTracer.mark('main.runApp_returned');
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  bool _v2BootStarted = false;

  late final AppLifecycleListener _lifecycle;

  /// Keeps the sync supervisor alive once it starts.
  ProviderSubscription<SyncSupervisor?>? _syncSupervisor;

  @override
  void initState() {
    super.initState();
    // iOS may hand over the crashes of earlier runs a while after the
    // launch.
    _lifecycle = AppLifecycleListener(onResume: _keepCrashes);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _syncSupervisor?.close();
    super.dispose();
  }

  /// Wires the app logger to its database and file, so that what was
  /// caught at boot is kept even if no screen reads the logger, and keeps
  /// the crashes of earlier runs that only the platform saw.
  void _keepCrashes() {
    if (!mounted) return;
    unawaited(
      NativeCrashReports(
        logger: ref.read(appLoggerProvider),
        preferences: ref.read(sharedPreferencesProvider),
      ).collect(),
    );
  }

  /// Starts the supervisor that reconnects a failed chain and retries a
  /// failed boot, in the foreground. A listener keeps it without rebuilding
  /// the app.
  void _superviseSync() {
    if (!mounted) return;
    _syncSupervisor ??= ref.listenManual(syncSupervisorProvider, (_, _) {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_v2BootStarted) {
      _v2BootStarted = true;
      BootTracer.mark('app.first_build');
      // Trigger the V2 lifecycle exactly once on first build. The controller's
      // state machine handles existing-wallet vs. needs-setup branching: an
      // existing wallet runs the full boot pipeline; a fresh install waits for
      // the setup flow to invoke `start()` again after persisting the mnemonic.
      Future.microtask(() async {
        BootTracer.mark('app.controller.resolving');
        final c = await ref.read(appLifecycleControllerProvider.future);
        BootTracer.mark('app.controller.resolved');
        await c.start();
        BootTracer.mark('app.controller.start_returned');
      });
      // After the first frame: off the path to it.
      WidgetsBinding.instance.addPostFrameCallback((_) => _keepCrashes());
      WidgetsBinding.instance.addPostFrameCallback((_) => _superviseSync());
    }
    ref.read(connectivityProvider);
    // Checks a failed session again when the device is back online.
    ref.watch(sessionRecoveryProvider);
    // Resumes the stored pegs once the wallet is open.
    ref.watch(pegFollowUpProvider);
    // Resumes the cross-chain transfers once the wallet is open, and again
    // back from the background.
    ref.watch(crossChainFollowUpProvider);
    // Brings back the deposits and the transfers after a reinstall.
    ref.watch(historyRestoreProvider);
    final themeMode = ref.watch(themeModeProvider);
    final locale = ref.watch(localeProvider);
    return LevelChangeListener(
      child: AppForegroundObserver(
        child: TransactionStatusListener(
          // Shows the outcome of a send whose review went away first.
          child: SendOutcomeListener(
            child: PixStatusListener(
              child: MaterialApp.router(
                title: 'Mooze',
                debugShowCheckedModeBanner: false,
                theme: AppTheme.lightTheme(context),
                darkTheme: AppTheme.darkTheme(context),
                themeMode: themeMode,
                locale: locale,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                localeResolutionCallback: (deviceLocale, supported) {
                  if (deviceLocale != null) {
                    for (final l in supported) {
                      if (l.languageCode == deviceLocale.languageCode) return l;
                    }
                  }
                  return const Locale('en');
                },
                routerConfig: router,
                // The session lock lives above the router, not inside it: stacking
                // it over the navigator keeps the current screen mounted, so the
                // lock clears back to exactly where the user was, with no route
                // push/pop. The gate collapses to nothing while unlocked.
                //
                // The native cover of iOS hides the app as it leaves the
                // foreground, before the snapshot of the app switcher and the
                // screen turning off, which the shield of Flutter may miss.
                builder: (context, navigator) {
                  return NativePrivacyCoverBridge(
                    // Shows the outcome of a swap whose confirm sheet went
                    // away first.
                    child: SwapOutcomeListener(
                      // Over the lock screen too: a test-network build
                      // always says so.
                      child: TestNetworkBanner(
                        child: Stack(
                          children: [
                            navigator ?? const SizedBox.shrink(),
                            const SessionLockGate(),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
