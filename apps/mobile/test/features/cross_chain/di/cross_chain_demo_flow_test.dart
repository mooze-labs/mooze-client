import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_dev_samples.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_preview_data.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/providers/send/cross_chain_send_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/receive/cross_chain_receive_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_result_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_review_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_deposit_instructions.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_conversion_scene.dart';
import 'package:mooze_mobile/features/cross_chain/routes.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/infra/core/core_operations_repository.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/fake_clock.dart';
import '../../../support/fake_mooze_core.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

/// The demo of the developer screen walks the real screens on the fakes of
/// the preview: on a test network, without the backend, and with a core
/// that records every call.
void main() {
  late FakeMoozeCore core;
  late List<String> funded;

  setUp(() {
    core = FakeMoozeCore();
    funded = [];
  });

  Future<TestApp> open(WidgetTester tester, String path) async {
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('hub')),
      clock: FakeClock(DateTime.now()),
      routes: [
        GoRoute(
          path: CrossChainPaths.receive,
          builder: (_, _) => const CrossChainReceiveScreen(),
        ),
        GoRoute(
          path: CrossChainPaths.send,
          builder: (_, _) => const CrossChainSendScreen(),
        ),
        GoRoute(
          path: CrossChainPaths.sendReview,
          builder: (_, _) => const CrossChainSendReviewScreen(),
        ),
        GoRoute(
          path: CrossChainPaths.sendResult,
          builder: (_, _) => const CrossChainSendResultScreen(),
        ),
      ],
      stubs: ['/home', CrossChainPaths.transfer],
      overrides: [
        moozeCoreProvider.overrideWith((ref) async => core),
        walletIdProvider.overrideWith((ref) async => 'wallet-1'),
        appNetworkProvider.overrideWithValue(AppNetwork.testnet),
        crossChainAddressRulesProvider.overrideWithValue(
          FakeCrossChainAddressRules(),
        ),
        operationsRepositoryProvider.overrideWithValue(_EmptyJournal()),
        crossChainAfterFundingProvider.overrideWithValue(
          () async => funded.add('sync'),
        ),
        RecordedAnalytics().providerOverride,
      ],
      before: (container) =>
          container.read(crossChainDemoProvider.notifier).state = true,
    );
    unawaited(app.router.push(path));
    await app.settle(tester);
    return app;
  }

  Future<void> tapAndSettle(
    WidgetTester tester,
    TestApp app,
    String key,
  ) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle(tester);
  }

  testWidgets('a receive reaches its QR code, with an address no network '
      'accepts', (tester) async {
    final app = await open(tester, CrossChainPaths.receive);

    await tapAndSettle(tester, app, 'cross_chain_receive_coin_usdt');
    await tapAndSettle(tester, app, 'cross_chain_receive_next');
    await tapAndSettle(tester, app, 'cross_chain_receive_route_usdt_tron');
    await tapAndSettle(tester, app, 'cross_chain_receive_next');
    await tapAndSettle(tester, app, 'cross_chain_receive_generate');
    // The scene plays out before the address shows.
    expect(find.byType(CrossChainReceiveScene), findsOneWidget);
    await app.settle(tester, frames: 40);

    expect(find.byType(CrossChainDepositInstructions), findsOneWidget);
    final address = previewDepositAddress(CrossChainNetwork.tron);
    // The QR code holds the address no network accepts.
    expect(tester.widget<PixQrPanel>(find.byType(PixQrPanel)).data, address);
    final made = app.read(crossChainDemoStoreProvider).transfers.single;
    expect(made.depositAddress, address);
    expect(core.calls, isEmpty);
    await app.close(tester);
  });

  testWidgets('a send reaches its result without the wallet', (tester) async {
    final app = await open(tester, CrossChainPaths.send);

    await tapAndSettle(tester, app, 'cross_chain_coin_usdt');
    await tapAndSettle(tester, app, 'cross_chain_send_next');
    await tapAndSettle(tester, app, 'cross_chain_network_tron');
    await tapAndSettle(tester, app, 'cross_chain_send_next');
    final address = find.byKey(const ValueKey('cross_chain_address_field'));
    await tester.ensureVisible(address);
    await tester.enterText(address, tronAddress);
    await tester.pump();
    await tapAndSettle(tester, app, 'cross_chain_send_next');
    final amount = find.byKey(const ValueKey('cross_chain_amount_field'));
    await tester.ensureVisible(amount);
    await tester.enterText(amount, '100');
    await tester.pump();
    await tapAndSettle(tester, app, 'cross_chain_send_continue');

    final slide = find.byKey(const ValueKey('cross_chain_review_slide'));
    await tester.ensureVisible(slide);
    await slideToConfirm(tester);
    await app.settle(tester);

    expect(
      find.text(_t.cross_chain_send_sent_body('TRON', 'USDT')),
      findsOneWidget,
    );
    final sent = app.read(crossChainDemoStoreProvider).transfers.single;
    expect(sent.direction, CrossChainDirection.send);
    expect(sent.amountUnits, 100 * 100000000);
    expect(core.calls, isEmpty);
    await app.close(tester);
  });
}

class _EmptyJournal implements OperationsRepository {
  @override
  Future<List<OutgoingOperation>> list() async => const [];

  @override
  Future<List<OutgoingOperation>> check(ChainId wallet) async => const [];

  @override
  Future<OutgoingOperation> rebroadcast(String localId) =>
      throw UnimplementedError();

  @override
  Future<int> unreadableCount() async => 0;
}
