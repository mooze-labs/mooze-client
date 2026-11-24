import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart' show MoozeCore;
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/api_pix_payment_link_repository.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/api_pix_withdrawal_repository.dart';
import 'package:mooze_mobile/features/swap/data/services/core_sideswap_session.dart';
import 'package:mooze_mobile/infra/core/mooze_api_client.dart';

/// Stands for a key wherever a build passes one. A test never holds a real
/// key.
const _fakeKey = 'fake-key-for-tests-0000';

Env _release(Map<String, String> defines, {List<String> debug = const []}) =>
    Env.fromDefines(defines, release: true, debugDefines: debug);

/// The defines of `config/posthog.production.json`, which the CI builds and
/// docs/analytics.md pass with `--dart-define-from-file`.
Map<String, String> _posthogProductionDefines() {
  final file = File('config/posthog.production.json');
  return (jsonDecode(file.readAsStringSync()) as Map<String, dynamic>)
      .cast<String, String>();
}

void main() {
  group('values', () {
    test('a build with no define keeps the values of today', () {
      final env = Env.fromDefines(const {}, release: false);

      expect(env.backendApiUrl, 'https://api.mooze.app');
      expect(env.backendApiUrlOverride, isNull);
      expect(env.paymentLinkApiUrl, 'https://pay.mooze.app');
      expect(env.sideswapUrl, isNull);
      expect(env.sideswapApiKey, Env.defaultSideswapApiKey);
      expect(env.posthogToken, isEmpty);
      expect(env.posthogHost, isEmpty);
      expect(env.analyticsEnvironment, 'development');
      expect(env.updateDataHost, 'mooze-public.s3.us-east-1.amazonaws.com');
      expect(env.ipAddressApiUrl, 'https://api.ipify.org?format=json');
      expect(env.networkDefines, isEmpty);
      expect(env.debugDefines, isEmpty);
      expect(env.network, AppNetwork.mainnet);
    });

    test('the configuration of this run, which sets no define, is that', () {
      final env = Env.current;
      final none = Env.fromDefines(const {}, release: false);

      expect(env.release, isFalse);
      expect(env.backendApiUrlOverride, none.backendApiUrlOverride);
      expect(env.paymentLinkApiUrl, none.paymentLinkApiUrl);
      expect(env.sideswapUrl, none.sideswapUrl);
      expect(env.sideswapApiKey, none.sideswapApiKey);
      expect(env.posthogToken, none.posthogToken);
      expect(env.posthogHost, none.posthogHost);
      expect(env.analyticsEnvironment, none.analyticsEnvironment);
      expect(env.updateDataHost, none.updateDataHost);
      expect(env.ipAddressApiUrl, none.ipAddressApiUrl);
      expect(env.networkDefines, isEmpty);
      expect(env.debugDefines, isEmpty);
      expect(Env.bootTraceRequested, isFalse);
      expect(Env.mockRequests, isFalse);
    });

    test('a define replaces its default', () {
      final env = Env.fromDefines({
        'BACKEND_API_URL': 'https://staging.example',
        'PAYMENT_LINK_API_URL': 'https://pay.staging.example',
        'SIDESWAP_URL': 'wss://sideswap.staging.example/ws',
        'SIDESWAP_API_KEY': _fakeKey,
        'POSTHOG_TOKEN': 'phc_fake',
        'POSTHOG_HOST': 'https://eu.i.posthog.com',
        'ANALYTICS_ENVIRONMENT': 'staging',
        'UPDATE_DATA_URL': 'updates.staging.example',
        'IP_ADDRESS_API_URL': 'https://ip.staging.example',
        'MOOZE_NETWORK': 'testnet',
      }, release: false);

      expect(env.backendApiUrl, 'https://staging.example');
      expect(env.backendApiUrlOverride, 'https://staging.example');
      expect(env.paymentLinkApiUrl, 'https://pay.staging.example');
      expect(env.sideswapUrl, 'wss://sideswap.staging.example/ws');
      expect(env.sideswapApiKey, _fakeKey);
      expect(env.posthogToken, 'phc_fake');
      expect(env.posthogHost, 'https://eu.i.posthog.com');
      expect(env.analyticsEnvironment, 'staging');
      expect(env.updateDataHost, 'updates.staging.example');
      expect(env.ipAddressApiUrl, 'https://ip.staging.example');
      expect(env.networkDefines, {'MOOZE_NETWORK': 'testnet'});
    });

    test('a define set to an empty text counts as not set', () {
      final env = _release({
        'BACKEND_API_URL': '',
        'PAYMENT_LINK_API_URL': '',
        'SIDESWAP_URL': '',
        'SIDESWAP_API_KEY': '',
        'POSTHOG_HOST': '',
        'ANALYTICS_ENVIRONMENT': '',
        'UPDATE_DATA_URL': '',
        'IP_ADDRESS_API_URL': '',
        'MOOZE_NETWORK': '',
        'BLOCKCHAIN_NETWORK_TYPE': '',
      });

      expect(env.backendApiUrlOverride, isNull);
      expect(env.paymentLinkApiUrl, Env.defaultPaymentLinkApiUrl);
      expect(env.sideswapUrl, isNull);
      expect(env.sideswapApiKey, Env.defaultSideswapApiKey);
      expect(env.analyticsEnvironment, Env.defaultAnalyticsEnvironment);
      expect(env.updateDataHost, Env.defaultUpdateDataHost);
      expect(env.ipAddressApiUrl, Env.defaultIpAddressApiUrl);
      expect(env.networkDefines, isEmpty);
      expect(env.releaseProblems, isEmpty);
    });
  });

  group('the network', () {
    test('outside release, MOOZE_NETWORK picks a test network', () {
      for (final network in AppNetwork.values) {
        final env = Env.fromDefines({
          'MOOZE_NETWORK': network.name,
        }, release: false);
        expect(env.network, network);
        expect(env.networkProblem, isNull);
      }
    });

    test('a release build runs on mainnet whatever MOOZE_NETWORK says', () {
      for (final name in ['testnet', 'regtest', 'signet']) {
        final env = _release({'MOOZE_NETWORK': name});
        expect(env.network, AppNetwork.mainnet, reason: name);
        expect(env.networkProblem, isNull, reason: name);
      }
    });

    test('the older BLOCKCHAIN_NETWORK_TYPE never picks it: the '
        '"Development" launch stays on mainnet', () {
      final env = Env.fromDefines({
        'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
      }, release: false);
      expect(env.network, AppNetwork.mainnet);
      expect(env.networkProblem, isNull);
      // MOOZE_NETWORK wins next to it.
      expect(
        Env.fromDefines({
          'MOOZE_NETWORK': 'regtest',
          'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
        }, release: false).network,
        AppNetwork.regtest,
      );
    });

    test('a name that is not a network leaves mainnet, and says so', () {
      for (final name in ['TESTNET', 'test', ' testnet', 'signet']) {
        final env = Env.fromDefines({'MOOZE_NETWORK': name}, release: false);
        expect(env.network, AppNetwork.mainnet, reason: name);
        expect(env.networkProblem, contains('MOOZE_NETWORK'), reason: name);
      }
    });

    test('the network of this run is the constant of the build', () {
      expect(Env.current.network, Env.buildNetwork);
    });
  });

  group('the release builds of today start', () {
    test('no define: a plain flutter build, or an Xcode archive', () {
      expect(_release(const {}).releaseProblems, isEmpty);
    });

    test('CI and docs/analytics.md: the PostHog production config', () {
      final defines = _posthogProductionDefines();
      expect(defines['POSTHOG_HOST'], isNotEmpty);

      expect(_release(defines).releaseProblems, isEmpty);
    });

    test('README: the SideSwap key, with or without the PostHog config', () {
      expect(_release({'SIDESWAP_API_KEY': _fakeKey}).releaseProblems, isEmpty);
      expect(
        _release({
          ..._posthogProductionDefines(),
          'SIDESWAP_API_KEY': _fakeKey,
        }).releaseProblems,
        isEmpty,
      );
    });

    test('.vscode/launch.json "Production", and the build command there', () {
      // A define the app does not read, such as the retired Breez key, is
      // not seen at all.
      final launchProduction = {
        'BREEZ_API_KEY': _fakeKey,
        'BLOCKCHAIN_NETWORK_TYPE': 'mainnet',
        'BACKEND_API_URL': 'https://api.mooze.app',
      };
      expect(_release(launchProduction).releaseProblems, isEmpty);
      expect(
        _release({'BACKEND_API_URL': 'https://api.mooze.app'}).releaseProblems,
        isEmpty,
      );
    });

    test('the default of every define is on its allowlist', () {
      final env = _release({
        'BACKEND_API_URL': Env.defaultBackendApiUrl,
        'PAYMENT_LINK_API_URL': Env.defaultPaymentLinkApiUrl,
        'SIDESWAP_URL': 'wss://api.sideswap.io/json-rpc-ws',
        'POSTHOG_HOST': 'https://us.i.posthog.com',
        'UPDATE_DATA_URL': Env.defaultUpdateDataHost,
        'IP_ADDRESS_API_URL': Env.defaultIpAddressApiUrl,
        'MOOZE_NETWORK': 'mainnet',
        'BLOCKCHAIN_NETWORK_TYPE': 'Mainnet',
      });

      expect(env.releaseProblems, isEmpty);
    });
  });

  group('a release refuses', () {
    test('a backend over http', () {
      expect(
        _release({'BACKEND_API_URL': 'http://api.mooze.app'}).releaseProblems,
        ['BACKEND_API_URL: uses http, not https'],
      );
    });

    test('a backend on a host off the allowlist', () {
      expect(
        _release({
          'BACKEND_API_URL': 'https://api.mooze.app.evil.example',
        }).releaseProblems,
        ['BACKEND_API_URL: host api.mooze.app.evil.example is not allowed'],
      );
    });

    test('each URL on the host of another define', () {
      // The session token goes to the backend only, and so on.
      expect(
        _release({
          'BACKEND_API_URL': 'https://pay.mooze.app',
          'PAYMENT_LINK_API_URL': 'https://api.mooze.app',
          'SIDESWAP_URL': 'wss://api.mooze.app',
          'POSTHOG_HOST': 'https://api.sideswap.io',
          'UPDATE_DATA_URL': 'us.i.posthog.com',
          'IP_ADDRESS_API_URL': 'https://api.mooze.app',
        }).releaseProblems,
        [
          'BACKEND_API_URL: host pay.mooze.app is not allowed',
          'PAYMENT_LINK_API_URL: host api.mooze.app is not allowed',
          'SIDESWAP_URL: host api.mooze.app is not allowed',
          'POSTHOG_HOST: host api.sideswap.io is not allowed',
          'UPDATE_DATA_URL: host us.i.posthog.com is not allowed',
          'IP_ADDRESS_API_URL: host api.mooze.app is not allowed',
        ],
      );
    });

    test('the other URLs over http', () {
      expect(
        _release({
          'PAYMENT_LINK_API_URL': 'http://pay.mooze.app',
          'SIDESWAP_URL': 'ws://api.sideswap.io/json-rpc-ws',
          'POSTHOG_HOST': 'http://us.i.posthog.com',
          'IP_ADDRESS_API_URL': 'http://api.ipify.org',
        }).releaseProblems,
        [
          'PAYMENT_LINK_API_URL: uses http, not https',
          'SIDESWAP_URL: uses ws, not wss',
          'POSTHOG_HOST: uses http, not https',
          'IP_ADDRESS_API_URL: uses http, not https',
        ],
      );
    });

    test('a value that is not a URL, or an update host that is a URL', () {
      expect(
        _release({
          'BACKEND_API_URL': 'api.mooze.app',
          'SIDESWAP_URL': 'wss://',
          'UPDATE_DATA_URL': 'https://mooze-public.s3.us-east-1.amazonaws.com',
        }).releaseProblems,
        [
          'BACKEND_API_URL: not a valid https URL',
          'SIDESWAP_URL: not a valid wss URL',
          'UPDATE_DATA_URL: not a host name',
        ],
      );
    });

    test('a network other than mainnet, under either name', () {
      expect(_release({'MOOZE_NETWORK': 'testnet'}).releaseProblems, [
        'MOOZE_NETWORK: not mainnet; the app runs on mainnet only',
      ]);
      expect(_release({'BLOCKCHAIN_NETWORK_TYPE': 'regtest'}).releaseProblems, [
        'BLOCKCHAIN_NETWORK_TYPE: not mainnet; the app runs on mainnet only',
      ]);
      expect(
        _release({
          'MOOZE_NETWORK': 'mainnet',
          'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
        }).releaseProblems,
        hasLength(1),
      );
    });

    test('a debug define', () {
      expect(
        _release(
          const {},
          debug: ['MOOZE_BOOT_TRACE', 'MOCK_REQUESTS'],
        ).releaseProblems,
        [
          'MOOZE_BOOT_TRACE: for debug builds only',
          'MOCK_REQUESTS: for debug builds only',
        ],
      );
    });

    test('without quoting a key, credentials, a path or a query', () {
      final problems = _release({
        'SIDESWAP_API_KEY': _fakeKey,
        'POSTHOG_TOKEN': 'phc_$_fakeKey',
        'BACKEND_API_URL': 'https://user:$_fakeKey@evil.example/x?token=t1',
        'PAYMENT_LINK_API_URL': 'not a url $_fakeKey',
        'UPDATE_DATA_URL': 'evil.example/$_fakeKey',
      }).releaseProblems.join('\n');

      expect(problems, contains('BACKEND_API_URL: host evil.example'));
      for (final secret in [_fakeKey, 'user', '/x', 'token', 't1']) {
        expect(problems, isNot(contains(secret)));
      }
    });
  });

  test('outside release the same problems are found, for a warning', () {
    final env = Env.fromDefines({
      'BACKEND_API_URL': 'http://localhost:3000',
      'BLOCKCHAIN_NETWORK_TYPE': 'testnet',
    }, release: false);

    expect(env.release, isFalse);
    expect(env.releaseProblems, [
      'BACKEND_API_URL: uses http, not https',
      'BLOCKCHAIN_NETWORK_TYPE: not mainnet; the app runs on mainnet only',
    ]);
  });

  group('the code takes its values from Env', () {
    test('the backend and payment-link clients', () {
      final client = MoozeApiClient(() => Completer<MoozeCore>().future);

      expect(client.dio().options.baseUrl, Env.current.backendApiUrl);
      expect(
        ApiPixWithdrawalRepository.createDio().options.baseUrl,
        Env.current.backendApiUrl,
      );
      expect(
        ApiPixPaymentLinkRepository.createDio().options.baseUrl,
        Env.current.paymentLinkApiUrl,
      );
    });

    test('the SideSwap session', () {
      final session = CoreSideswapSession(core: Completer<MoozeCore>().future);

      expect(session.apiKey, Env.current.sideswapApiKey);
      expect(session.url, Env.current.sideswapUrl);
    });
  });

  test('only lib/app/env.dart reads a define', () {
    final read = RegExp(
      r'\b(?:String|bool|int)\.(?:fromEnvironment|hasEnvironment)\(',
    );
    final offenders = [
      for (final file in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart') &&
            !file.path.endsWith('.g.dart') &&
            file.path.replaceAll(r'\', '/') != 'lib/app/env.dart' &&
            read.hasMatch(file.readAsStringSync()))
          file.path,
    ];

    expect(offenders, isEmpty);
  });
}
