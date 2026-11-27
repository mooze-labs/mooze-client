import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart'
    as legacy;
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/v2_legacy_transactions_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_market_card.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_row.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_section.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/balance_hero.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/home_tour.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_section.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../shared/fake_core_sync_helpers.dart';
import '../../../support/device_check_fakes.dart';
import '../../../support/fake_wallet.dart';
import '../../../support/pump_app.dart';

class _QuietDeposits extends Fake implements PixRepository {
  @override
  Stream<PixStatusEvent> get statusUpdates => const Stream.empty();
}

/// The home on a phone stacks the balance, the assets and the transactions;
/// on a wide tablet the transactions open a second column beside them, and
/// the content keeps a readable width.
void main() {
  useCoreSyncHelpers();

  /// [count] received payments of the last days, newest first.
  List<legacy.Transaction> received(int count) => [
    for (var i = 0; i < count; i++)
      legacy.Transaction(
        id: 'tx-$i',
        amount: BigInt.from(10000 + i),
        blockchain: Blockchain.liquid,
        asset: Asset.lbtc,
        type: legacy.TransactionType.receive,
        status: legacy.TransactionStatus.confirmed,
        createdAt: DateTime(2026, 11, 20).subtract(Duration(hours: i)),
        confirmations: 10,
      ),
  ];

  Future<TestApp> open(
    WidgetTester tester,
    Size size, {
    int transactions = 0,
  }) async {
    PackageInfo.setMockInitialValues(
      appName: 'Mooze',
      packageName: 'app.mooze',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      routes: buildWalletRoutes(devRoutesEnabled: false),
      initialLocation: '/home',
      wallet: wallet,
      size: size,
      preferences: {
        GuidedTourSeen.prefsKeyOf(HomeTour.id): true,
        GuidedTourSeen.prefsKeyOf(SwapTour.id): true,
      },
      overrides: [
        deviceCheckOverride(fakeDeviceCheck()),
        pixRepositoryProvider.overrideWithValue(_QuietDeposits()),
        v2.syncStateProvider.overrideWith((ref) => const Stream.empty()),
        if (transactions > 0)
          v2LegacyTransactionsProvider.overrideWith(
            (ref) => Stream.value(received(transactions)),
          ),
      ],
    );
    await app.settle(tester, frames: 20);
    return app;
  }

  testWidgets('on a phone the transactions come below the assets', (
    tester,
  ) async {
    // The test font is wider than the app's: a large phone keeps it whole.
    final app = await open(tester, const Size(580, 1400));

    final assets = tester.getRect(find.byType(AssetSection));
    final transactions = tester.getRect(find.byType(TransactionSection));
    expect(transactions.top, greaterThanOrEqualTo(assets.bottom));
    expect(transactions.left, assets.left);
    expect(assets.left, AdaptiveLayout.phoneGutter);
    await app.close(tester);
  });

  testWidgets('on a wide tablet the transactions open a second column', (
    tester,
  ) async {
    final app = await open(tester, const Size(1376, 1032));

    final balance = tester.getRect(find.byType(BalanceHero));
    final assets = tester.getRect(find.byType(AssetSection));
    final transactions = tester.getRect(find.byType(TransactionSection));
    expect(transactions.left, greaterThan(assets.right));
    expect(transactions.top, balance.top);
    // The two columns stay within the content width, centred.
    expect(
      transactions.right - balance.left,
      lessThanOrEqualTo(AdaptiveLayout.twoColumnWidth),
    );
    expect((balance.left + transactions.right) / 2, closeTo(688, 1));
    await app.close(tester);
  });

  testWidgets('a phone previews the 5 newest transactions', (tester) async {
    final app = await open(tester, const Size(580, 2400), transactions: 20);

    expect(find.byType(HomeTransactionItem), findsNWidgets(5));
    await app.close(tester);
  });

  testWidgets('a wide tablet fills its second column with 15 transactions', (
    tester,
  ) async {
    final app = await open(tester, const Size(1376, 2400), transactions: 20);

    expect(find.byType(HomeTransactionItem), findsNWidgets(15));
    await app.close(tester);
  });

  testWidgets('a phone lists its favourite assets as rows with a sparkline', (
    tester,
  ) async {
    final app = await open(tester, const Size(580, 1400));

    expect(find.byType(AssetMarketCard), findsNothing);
    expect(find.byType(AssetRow), findsNWidgets(2));
    await app.close(tester);
  });

  testWidgets('a wide tablet shows each favourite asset in a card with the '
      'chart of its day', (tester) async {
    final app = await open(tester, const Size(1376, 1600));

    expect(find.byType(AssetMarketCard), findsNWidgets(2));
    // The cards stay in the first column, beside the transactions.
    final card = tester.getRect(find.byType(AssetMarketCard).first);
    final transactions = tester.getRect(find.byType(TransactionSection));
    expect(card.right, lessThan(transactions.left));
    await app.close(tester);
  });
}
