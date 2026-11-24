import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/app/network/test_network_guard.dart';

void main() {
  /// The ids the guard was asked for.
  late List<String> asked;

  setUp(() => asked = []);

  TestNetworkGuard guard(Map<String, String> defines, {String? appId}) =>
      TestNetworkGuard(
        Env.fromDefines(defines, release: false),
        appId: () async {
          asked.add('appId');
          return appId ?? fail('the app id must not be read');
        },
      );

  test('a mainnet build starts at once, without asking the platform', () {
    expect(guard(const {}).check(), isNull);
    expect(guard({'MOOZE_NETWORK': 'mainnet'}).check(), isNull);
    // The older define never picks the network, so there is nothing to
    // check.
    expect(guard({'BLOCKCHAIN_NETWORK_TYPE': 'testnet'}).check(), isNull);
    expect(asked, isEmpty);
  });

  for (final network in ['testnet', 'regtest']) {
    test('$network starts in the test app', () async {
      final check = guard({
        'MOOZE_NETWORK': network,
      }, appId: 'com.moozelabs.mooze.dev').check();

      expect(check, isNotNull);
      expect(await check, isNull);
      expect(asked, ['appId']);
    });

    test('$network never starts in the production app, whose Keychain and '
        'data it would open', () async {
      for (final id in ['com.moozelabs.mooze', 'com.mooze.mooze']) {
        final problem = await guard({
          'MOOZE_NETWORK': network,
        }, appId: id).check();

        expect(problem, contains('MOOZE_NETWORK=$network'));
        expect(problem, contains('$id.dev'));
        expect(problem, contains('--flavor dev'));
      }
    });
  }

  test('an id that only holds ".dev" elsewhere is not the test app', () async {
    final problem = await guard({
      'MOOZE_NETWORK': 'testnet',
    }, appId: 'com.dev.mooze').check();

    expect(problem, isNotNull);
  });

  test('a MOOZE_NETWORK that is not a network does not start, so a debug '
      'run never falls back to mainnet unasked', () async {
    final problem = await guard({'MOOZE_NETWORK': 'TESTNET'}).check();

    expect(problem, contains('MOOZE_NETWORK: not a network'));
    expect(asked, isEmpty);
  });

  testWidgets('the refusal tells the developer what to do', (tester) async {
    await tester.pumpWidget(
      const TestNetworkRefusedApp(problem: 'build it with --flavor dev'),
    );

    expect(find.text('build it with --flavor dev'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
