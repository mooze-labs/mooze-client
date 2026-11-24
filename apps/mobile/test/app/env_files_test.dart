import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/env_guard.dart';
import 'package:mooze_mobile/database/database.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/log_config.dart';

import '../infra/core/core_test_fixtures.dart' show MemoryLogger;

/// The environment files that `--dart-define-from-file` passes, by name.
const _environments = ['dev', 'staging', 'production'];

/// The defines of a file of `config/`, as `--dart-define-from-file` reads
/// it: each value as its text.
Map<String, String> _defines(String path) =>
    (jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>).map(
      (name, value) => MapEntry(name, '$value'),
    );

Map<String, String> _environment(String name) =>
    _defines('config/env/$name.json');

/// What the fake exit throws, so that nothing runs after it.
class _Exited implements Exception {
  _Exited(this.code);
  final int code;
}

/// Records the critical entry and never reaches its storage, so the guard
/// stops after its timeout.
class _Logger implements AppLoggerService {
  final criticals = <String>[];

  @override
  void critical(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) => criticals.add('$tag $message $error');

  @override
  Future<void> initialize(AppDatabase database, {LogConfig? config}) =>
      Completer<void>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  // The guard wires the logger as `main` does.
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Logger logger;
  late List<String> warnings;
  late List<int> exits;

  setUp(() {
    logger = _Logger();
    warnings = [];
    exits = [];
  });

  /// The guard of a build with [defines]: release, or debug and profile.
  EnvGuard guard(Map<String, String> defines, {required bool release}) =>
      EnvGuard(
        Env.fromDefines(defines, release: release),
        logger,
        database: () => throw StateError('no database in this test'),
        exit: (code) {
          exits.add(code);
          throw _Exited(code);
        },
        console: MemoryLogger(),
        warn: warnings.add,
        persistTimeout: Duration.zero,
      );

  final refused = throwsA(
    isA<_Exited>().having((e) => e.code, 'code', EnvGuard.exitCode),
  );

  // A key in these files would ship with the repository. The keys keep
  // their defaults in env.dart or come from config/posthog.production.json.
  test('the files set only the service URLs the app reads', () {
    for (final name in _environments) {
      final defines = _environment(name);
      expect(defines, isNotEmpty, reason: name);
      for (final MapEntry(key: define, :value) in defines.entries) {
        expect(
          Env.releaseHosts.keys,
          contains(define),
          reason: '$name $define',
        );
        final uri = Uri.parse(value);
        expect(uri.hasScheme && uri.host.isNotEmpty, isTrue, reason: value);
        expect(uri.userInfo, isEmpty, reason: '$name $define');
        expect(uri.query, isEmpty, reason: '$name $define');
      }
    }
  });

  group('production', () {
    final production = _environment('production');

    test('starts in release, alone or with the PostHog config', () {
      expect(guard(production, release: true).check(), isNull);
      expect(
        guard({
          ...production,
          ..._defines('config/posthog.production.json'),
        }, release: true).check(),
        isNull,
      );
      expect(exits, isEmpty);
      expect(logger.criticals, isEmpty);
    });

    // A release build with no file reaches the same servers.
    test('names the servers of a build with no define', () {
      final env = Env.fromDefines(production, release: true);
      final none = Env.fromDefines(const {}, release: true);

      expect(env.backendApiUrl, none.backendApiUrl);
      expect(env.paymentLinkApiUrl, none.paymentLinkApiUrl);
      expect(env.sideswapUrl, none.sideswapUrl);
    });
  });

  // TestFlight and store builds use production data: their allowlist holds
  // the production hosts only.
  for (final name in ['dev', 'staging']) {
    group(name, () {
      final defines = _environment(name);

      test('is refused in release', () async {
        await expectLater(guard(defines, release: true).check(), refused);

        expect(exits, [EnvGuard.exitCode]);
        expect(logger.criticals.single, contains('BACKEND_API_URL'));
      });

      test('only warns in debug and profile', () {
        expect(guard(defines, release: false).check(), isNull);

        expect(exits, isEmpty);
        expect(logger.criticals, isEmpty);
        expect(warnings.single, contains('a release build would refuse'));
        expect(warnings.single, contains('BACKEND_API_URL'));
      });
    });
  }

  test('dev reaches the local container', () {
    final env = Env.fromDefines(_environment('dev'), release: false);

    expect(env.backendApiUrl, 'http://localhost:3000');
  });

  // The test-network files name only the network: the servers stay the
  // defaults, and the Android build reads the same define for its app id.
  for (final network in [AppNetwork.testnet, AppNetwork.regtest]) {
    group(network.name, () {
      final defines = _environment(network.name);

      test('sets the network alone', () {
        expect(defines, {'MOOZE_NETWORK': network.name});
      });

      test('runs on its network in debug and profile', () {
        final env = Env.fromDefines(defines, release: false);

        expect(env.network, network);
        expect(env.networkProblem, isNull);
        expect(env.backendApiUrl, Env.defaultBackendApiUrl);
      });

      test('is refused in release', () async {
        await expectLater(guard(defines, release: true).check(), refused);

        expect(exits, [EnvGuard.exitCode]);
        expect(logger.criticals.single, contains('MOOZE_NETWORK'));
      });
    });
  }
}
