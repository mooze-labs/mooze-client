import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../domain/entities/chain.dart';
import '../env.dart';

/// The app id suffix of the test-network app. The Android build adds it
/// when `MOOZE_NETWORK` names a test network; the iOS `dev` configurations
/// carry it (`--flavor dev`).
const testNetworkAppIdSuffix = '.dev';

/// Keeps a test network out of the production app.
///
/// Under the production app id, a test-network build would open the
/// Keychain, preferences and core data of the production app on the
/// device: the recovery phrase of a real wallet on testnet, and testnet
/// history in the stores of the real wallet. So a test network runs only
/// in an app whose id ends in [testNetworkAppIdSuffix], which installs
/// beside production and shares nothing with it.
///
/// It runs in `main` before anything reads a secure item. A mainnet build
/// asks the platform nothing.
class TestNetworkGuard {
  TestNetworkGuard(this.env, {Future<String> Function()? appId})
    : _appId = appId ?? _platformAppId;

  final Env env;
  final Future<String> Function() _appId;

  /// Null when the app may start now: on mainnet. Otherwise a future of
  /// why it may not start, or of null when it may.
  Future<String?>? check() {
    if (env.networkProblem case final problem?) return Future.value(problem);
    if (env.network == AppNetwork.mainnet) return null;
    return _checkAppId();
  }

  Future<String?> _checkAppId() async {
    final id = await _appId();
    if (id.endsWith(testNetworkAppIdSuffix)) return null;
    return 'MOOZE_NETWORK=${env.network.name} runs only in the test app '
        '$id$testNetworkAppIdSuffix, never in $id. On iOS, build it with '
        '--flavor dev.';
  }

  static Future<String> _platformAppId() async =>
      (await PackageInfo.fromPlatform()).packageName;
}

/// What a refused test-network build shows instead of the app. For
/// developers only: no release build gets here.
class TestNetworkRefusedApp extends StatelessWidget {
  const TestNetworkRefusedApp({super.key, required this.problem});

  final String problem;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(problem, textAlign: TextAlign.center),
            ),
          ),
        ),
      ),
    );
  }
}
