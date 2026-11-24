import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:connectivity_plus/connectivity_plus.dart';

class ConnectivityState {
  final bool isOnline;
  final DateTime lastUpdate;
  final int consecutiveFailures;

  ConnectivityState({
    required this.isOnline,
    required this.lastUpdate,
    this.consecutiveFailures = 0,
  });

  ConnectivityState copyWith({
    bool? isOnline,
    DateTime? lastUpdate,
    int? consecutiveFailures,
  }) {
    return ConnectivityState(
      isOnline: isOnline ?? this.isOnline,
      lastUpdate: lastUpdate ?? this.lastUpdate,
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
    );
  }
}

/// Whether the app is online.
///
/// The network the device reports decides when it has none: no probe of
/// the internet brings the app online then. A probe only runs while the
/// device reports a network.
class ConnectivityNotifier extends StateNotifier<ConnectivityState> {
  Timer? _connectivityTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  final Connectivity _connectivity;
  final Future<bool> Function() _reachesInternet;

  /// Whether the device reported a network the last time it told.
  bool _deviceHasNetwork = true;

  /// [connectivity] reports the network of the device, and
  /// [reachesInternet] probes the internet over it. Tests pass fakes.
  ConnectivityNotifier({
    Connectivity? connectivity,
    Future<bool> Function()? reachesInternet,
  }) : _connectivity = connectivity ?? Connectivity(),
       _reachesInternet = reachesInternet ?? _lookupTestHosts,
       super(
         ConnectivityState(
           isOnline: true,
           lastUpdate: DateTime.now(),
           consecutiveFailures: 0,
         ),
       ) {
    _initConnectivityMonitoring();
  }

  void _initConnectivityMonitoring() {
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
    );

    _startPeriodicConnectivityCheck();

    _checkDeviceConnectivity();
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final hasNetworkConnection = results.any(
      (result) =>
          result == ConnectivityResult.wifi ||
          result == ConnectivityResult.mobile ||
          result == ConnectivityResult.ethernet,
    );
    _deviceHasNetwork = hasNetworkConnection;

    if (!hasNetworkConnection) {
      markOffline();
    } else {
      _checkRealConnectivity();
    }
  }

  /// Asks the device for its network, as the stream would tell it. The
  /// periodic check asks too, so a change the stream missed shows within a
  /// period.
  Future<void> _checkDeviceConnectivity() async {
    final List<ConnectivityResult> results;
    try {
      results = await _connectivity.checkConnectivity();
    } catch (_) {
      // No answer from the platform: the state stays as it is.
      return;
    }
    if (!mounted) return;
    _onConnectivityChanged(results);
  }

  void _startPeriodicConnectivityCheck() {
    _connectivityTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _checkDeviceConnectivity(),
    );
  }

  @override
  void dispose() {
    _connectivityTimer?.cancel();
    _connectivitySubscription?.cancel();
    super.dispose();
  }

  void stopConnectivityCheck() {
    dispose();
  }

  Future<void> _checkRealConnectivity() async {
    final hasConnection = await _reachesInternet();
    // The device lost its network while the probe ran: its answer is late.
    if (!mounted || !_deviceHasNetwork) return;

    if (hasConnection) {
      if (!state.isOnline || state.consecutiveFailures > 0) {
        state = state.copyWith(
          isOnline: true,
          lastUpdate: DateTime.now(),
          consecutiveFailures: 0,
        );
      }
    } else {
      final newFailures = state.consecutiveFailures + 1;

      if (newFailures >= 2) {
        state = state.copyWith(
          isOnline: false,
          consecutiveFailures: newFailures,
        );
      } else {
        state = state.copyWith(consecutiveFailures: newFailures);
      }
    }
  }

  /// Whether a test host resolves. The IP literals resolve with no network
  /// at all, so this answers true even in airplane mode: only the network
  /// the device reports keeps the app offline then.
  static Future<bool> _lookupTestHosts() async {
    final List<String> testHosts = [
      '1.1.1.1',
      '8.8.8.8',
      'dns.google',
    ];

    for (final host in testHosts) {
      try {
        final result = await InternetAddress.lookup(
          host,
        ).timeout(const Duration(seconds: 3));

        if (result.isNotEmpty && result[0].rawAddress.isNotEmpty) {
          return true;
        }
      } catch (e) {
        continue;
      }
    }
    return false;
  }

  Future<void> checkConnectivity() async {
    await _checkDeviceConnectivity();
  }

  void _markOnlineInternal() {
    state = state.copyWith(
      isOnline: true,
      lastUpdate: DateTime.now(),
      consecutiveFailures: 0,
    );
  }

  void markOnline() {
    _connectivity.checkConnectivity().then((result) {
      final hasNetworkConnection = result.any(
        (result) =>
            result == ConnectivityResult.wifi ||
            result == ConnectivityResult.mobile ||
            result == ConnectivityResult.ethernet,
      );

      if (hasNetworkConnection) {
        _markOnlineInternal();
      } else {
        // No network
      }
    });
  }

  void markOffline() {
    state = state.copyWith(
      isOnline: false,
      consecutiveFailures: state.consecutiveFailures + 1,
    );
  }

  void updateLastCheck() {
    state = state.copyWith(lastUpdate: DateTime.now());
  }
}

final connectivityProvider =
    StateNotifierProvider<ConnectivityNotifier, ConnectivityState>((ref) {
      ref.keepAlive();
      return ConnectivityNotifier();
    });

final isOnlineProvider = Provider<bool>((ref) {
  return ref.watch(connectivityProvider).isOnline;
});

final isUsingCacheProvider = Provider<bool>((ref) {
  return !ref.watch(connectivityProvider).isOnline;
});

final connectivityCheckerProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    await ref.read(connectivityProvider.notifier).checkConnectivity();
  };
});
