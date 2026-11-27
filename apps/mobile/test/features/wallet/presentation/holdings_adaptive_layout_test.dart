import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/pix/receive_pix/data/models/pix_status_event.dart';
import 'package:mooze_mobile/features/pix/receive_pix/di/providers/pix_repository_provider.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/swap/presentation/widgets/swap_tour.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/allocation_donut.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/balance_hero.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/home_tour.dart';
import 'package:mooze_mobile/features/wallet/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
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

/// The holdings on a phone stack the balance and the allocation; on a wide
/// tablet the allocation opens a second column beside the balance, and the
/// content keeps a readable width.
void main() {
  useCoreSyncHelpers();
  final t = lookupAppLocalizations(const Locale('pt'));
  // The title of the allocation section: it shows with or without assets.
  final allocationTitle = find.text(t.wallet_holding_allocation_title);

  Future<TestApp> open(WidgetTester tester, Size size) async {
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
      initialLocation: '/asset',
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
      ],
    );
    await app.settle(tester, frames: 20);
    return app;
  }

  testWidgets('on a phone the allocation comes below the balance', (
    tester,
  ) async {
    // The test font is wider than the app's: a large phone keeps it whole.
    final app = await open(tester, const Size(580, 1400));

    final balance = tester.getRect(find.byType(BalanceHero));
    final allocation = tester.getRect(allocationTitle);
    expect(allocation.top, greaterThan(balance.bottom));
    expect(balance.left, AdaptiveLayout.phoneGutter);
    await app.close(tester);
  });

  testWidgets('on a wide tablet the allocation opens a second column', (
    tester,
  ) async {
    final app = await open(tester, const Size(1376, 1032));

    final balance = tester.getRect(find.byType(BalanceHero));
    final allocation = tester.getRect(allocationTitle);
    expect(allocation.left, greaterThan(balance.right));
    expect(allocation.top, lessThan(balance.bottom));
    // The two columns stay within the content width, centred.
    expect(balance.left, greaterThanOrEqualTo((1376 - 1040) / 2));
    expect(allocation.right, lessThanOrEqualTo(1376 - (1376 - 1040) / 2));
    await app.close(tester);
  });

  testWidgets('a phone has no ring of the allocation', (tester) async {
    final app = await open(tester, const Size(580, 1400));

    expect(find.byType(AllocationDonutCard), findsNothing);
    await app.close(tester);
  });

  testWidgets('a wide tablet shows the ring of the allocation below the '
      'balance', (tester) async {
    final app = await open(tester, const Size(1376, 1032));

    expect(find.byType(AllocationDonutCard), findsOneWidget);
    final balance = tester.getRect(find.byType(BalanceHero));
    final ring = tester.getRect(find.byType(AllocationDonutCard));
    expect(ring.top, greaterThanOrEqualTo(balance.bottom));
    expect(ring.left, balance.left);
    await app.close(tester);
  });
}
