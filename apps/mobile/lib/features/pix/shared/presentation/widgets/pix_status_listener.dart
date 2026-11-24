import 'dart:async';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/screens/pix_success_screen.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/screens/pix_error_screen.dart';
import 'package:mooze_mobile/routes.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/user/providers/user_data_provider.dart';

/// Shows the outcome of a Pix deposit, and keeps the deposits polled.
///
/// The core keeps its polls in memory, so a restart loses them. Once the
/// app is ready, and each time it comes back from the background (the
/// payer often pays in the bank app), the deposits that still wait for the
/// server are polled again.
class PixStatusListener extends ConsumerStatefulWidget {
  final Widget child;

  const PixStatusListener({super.key, required this.child});

  @override
  ConsumerState<PixStatusListener> createState() => _PixStatusListenerState();
}

class _PixStatusListenerState extends ConsumerState<PixStatusListener>
    with WidgetsBindingObserver {
  StreamSubscription<PixStatusEvent>? _subscription;
  ProviderSubscription<PixRepository>? _repositorySubscription;
  ProviderSubscription<AsyncValue<AppState>>? _appStateSubscription;
  final Set<String> _processedDeposits = {};

  /// The wallet is open: the core can read the deposits and the session.
  bool _appReady = false;

  /// The app left the foreground since the last resume. A Face ID prompt
  /// or a system sheet only makes it inactive, which does not count.
  bool _wasInBackground = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribeToRepository(ref.read(pixRepositoryProvider));
    _repositorySubscription = ref.listenManual(pixRepositoryProvider, (
      previous,
      next,
    ) {
      _subscription?.cancel();
      _subscribeToRepository(next);
      // A new repository polls nothing yet.
      _resumePolling();
    });
    _appStateSubscription = ref.listenManual<AsyncValue<AppState>>(
      appStateProvider,
      (previous, next) {
        final ready = next.valueOrNull?.phase == AppPhase.ready;
        if (ready == _appReady) return;
        _appReady = ready;
        _resumePolling();
      },
      fireImmediately: true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _wasInBackground = true;
        break;
      case AppLifecycleState.resumed:
        if (_wasInBackground) {
          _wasInBackground = false;
          _resumePolling();
        }
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  void _resumePolling() {
    if (!_appReady || !mounted) return;
    unawaited(ref.read(pixRepositoryProvider).resumePolling());
  }

  void _subscribeToRepository(PixRepository repository) {
    _subscription = repository.statusUpdates.listen((statusEvent) {
      // Observe every backend status, independently of UI notification deduplication.
      ref
          .read(pixAnalyticsProvider)
          .observe(statusEvent.depositId, statusEvent.status.name);
      if (_processedDeposits.contains(statusEvent.depositId)) {
        return;
      }

      if ((statusEvent.status == DepositStatus.underReview ||
              statusEvent.status == DepositStatus.depixSent ||
              statusEvent.status == DepositStatus.paid) &&
          mounted) {
        _processedDeposits.add(statusEvent.depositId);

        ref.invalidate(userDataProvider);

        Future.delayed(const Duration(milliseconds: 300), () {
          if (!mounted) return;

          repository.getDeposit(statusEvent.depositId).run().then((result) {
            if (!mounted) return;

            result.fold(
              (error) {
                // error fetch deposit
              },
              (depositOption) {
                if (!mounted) return;

                depositOption.fold(
                  () {
                    // deposit not found
                  },
                  (deposit) {
                    final navigatorContext = rootNavigatorKey.currentContext;
                    if (navigatorContext != null && mounted) {
                      try {
                        PixSuccessScreen.show(
                          navigatorContext,
                          asset: deposit.asset,
                          amountInCents: deposit.amountInCents,
                          assetAmount: deposit.assetAmount != null
                              ? deposit.assetAmount!.toDouble() / 100000000
                              : 0.0,
                          depositId: deposit.depositId,
                          blockchainTxid: deposit.blockchainTxid,
                          onClosed: () {
                            ref.invalidate(userDataProvider);
                          },
                        );
                      } catch (e, stack) {
                        // Only the screen: the history lists the deposit.
                        AppLoggerService().caught(
                          'PixStatus',
                          'deposit success screen not shown',
                          e,
                          stackTrace: stack,
                        );
                      }
                    } else {
                      debugPrint('Navigator context não disponível');
                    }
                  },
                );
              },
            );
          });
        });
      } else if (statusEvent.status == DepositStatus.failed && mounted) {
        _processedDeposits.add(statusEvent.depositId);
        ref.invalidate(userDataProvider);

        Future.delayed(const Duration(milliseconds: 300), () {
          if (!mounted) return;

          repository.getDeposit(statusEvent.depositId).run().then((result) {
            if (!mounted) return;

            result.fold(
              (error) {
                // error fetch deposit
              },
              (depositOption) {
                if (!mounted) return;

                depositOption.fold(
                  () {
                    // deposit not found
                  },
                  (deposit) {
                    final navigatorContext = rootNavigatorKey.currentContext;
                    // The backend's reason is for support, not the screen.
                    AppLoggerService().warning(
                      'PixStatus',
                      'Deposit failed: ${statusEvent.errorMessage}',
                    );
                    if (navigatorContext != null && mounted) {
                      try {
                        PixErrorScreen.show(
                          navigatorContext,
                          asset: deposit.asset,
                          amountInCents: deposit.amountInCents,
                          depositId: deposit.depositId,
                        );
                      } catch (e, stack) {
                        // As above: the history lists the deposit.
                        AppLoggerService().caught(
                          'PixStatus',
                          'deposit error screen not shown',
                          e,
                          stackTrace: stack,
                        );
                      }
                    } else {
                      debugPrint('Navigator context não disponível');
                    }
                  },
                );
              },
            );
          });
        });
      } else {
        debugPrint('Notification not sent for status ${statusEvent.status}');
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    _repositorySubscription?.close();
    _appStateSubscription?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
