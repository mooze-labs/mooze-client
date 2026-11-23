import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/di/v2_providers.dart';
import '../../../../shared/connectivity/providers/connectivity_provider.dart';
import '../../data/sync_supervisor.dart';

/// The one [SyncSupervisor] of the app, once the app's controller and the
/// sync exist. Null before.
///
/// The app keeps it alive from its root. It follows the foreground through
/// the app lifecycle, and checks at once when the device comes back
/// online. It lives as long as the controller: a failed boot and its
/// retries keep the same supervisor, so the wait between two tries keeps
/// growing.
final syncSupervisorProvider = Provider<SyncSupervisor?>((ref) {
  final app = ref.watch(appLifecycleControllerProvider).valueOrNull;
  final sync = ref.watch(syncOrchestratorProvider).valueOrNull;
  if (app == null || sync == null) return null;

  final supervisor = SyncSupervisor(
    app: app,
    sync: sync,
    credentials: ref.read(secureCredentialStoreProvider),
    logger: ref.read(loggerProvider),
    clock: ref.read(clockProvider),
    foreground: _isForeground(WidgetsBinding.instance.lifecycleState) ?? true,
  )..start();

  // A system prompt (Face ID, the device passcode) leaves the app inactive
  // for a while: that is still the foreground.
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      final foreground = _isForeground(state);
      if (foreground != null) supervisor.setForeground(foreground);
    },
  );

  ref.listen<bool>(isOnlineProvider, (was, now) {
    if (was == false && now) supervisor.onConnectivityRegained();
  });

  ref.onDispose(() {
    lifecycle.dispose();
    unawaited(supervisor.dispose());
  });
  return supervisor;
});

/// Whether [state] is the foreground; null for a state that does not tell.
bool? _isForeground(AppLifecycleState? state) => switch (state) {
  AppLifecycleState.resumed => true,
  AppLifecycleState.hidden ||
  AppLifecycleState.paused ||
  AppLifecycleState.detached => false,
  AppLifecycleState.inactive || null => null,
};
