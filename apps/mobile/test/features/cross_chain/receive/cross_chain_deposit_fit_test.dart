import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_deposit_instructions.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/themes/app_text_styles.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

/// The deposit page fits one screen of a regular phone, so nothing of the
/// deposit hides below the fold: the QR code takes the room the rest
/// leaves, between its smallest and its largest size.
void main() {
  // The wide test font would wrap every line, so the page lays out with the
  // app font, as on a phone.
  setUpAll(() async {
    final loader = FontLoader(AppTextStyles.fontFamily);
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        rootBundle.load('assets/fonts/geist-font/Geist/ttf/Geist-$weight.ttf'),
      );
    }
    await loader.load();
  });

  // The limits of the code, the ones of the wallet's own receive code.
  const smallestCode = 160.0;
  const largestCode = 248.0;

  final clock = FakeClock();
  const refund = '0x52908400098527886E0F7030069857D2E4169EE7';
  const qr = ValueKey('cross_chain_deposit_qr');

  CrossChainTransfer deposit({
    CrossChainNetwork network = CrossChainNetwork.ethereum,
    String address = evmAddress,
    String? memo,
    String? refundAddress,
  }) => fakeTransfer(
    id: 'receive-1',
    direction: CrossChainDirection.receive,
    network: network,
    coin: CrossChainCoin.usdc,
    phase: CrossChainPhase.awaitingDeposit,
    fixedRate: false,
    createdAt: clock.now(),
    expiresAt: clock.now().add(const Duration(days: 6, hours: 23)),
    depositAddress: address,
    depositMemo: memo,
    depositAmount: null,
    settleAmount: null,
    amountUnits: null,
    counterpartyAddress: liquidAddress,
    refundAddress: refundAddress,
  );

  final stellar = deposit(
    network: CrossChainNetwork.stellar,
    address: stellarAddress,
    memo: '7731905',
  );

  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  /// Opens the page on an iPhone of [size], with its status bar and home
  /// indicator, and returns its scroll position.
  Future<(ScrollPosition, TestApp)> open(
    WidgetTester tester,
    CrossChainTransfer transfer, {
    required Size size,
    required double statusBar,
    required double homeIndicator,
    double textScale = 1,
  }) async {
    final insets = FakeViewPadding(
      top: statusBar * 3,
      bottom: homeIndicator * 3,
    );
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpApp(
      tester,
      size: size,
      clock: clock,
      home: CrossChainDepositInstructions(
        created: transfer,
        onNewAddress: () {},
      ),
      overrides: trackingOverrides(
        repository: FakeCrossChainRepository(),
        tracker: FakeCrossChainTracker([transfer]),
      ),
    );
    await app.settle(tester, frames: 20);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    return (position, app);
  }

  double qrSize(WidgetTester tester) =>
      tester.widget<PixQrPanel>(find.byKey(qr)).size;

  Future<(ScrollPosition, TestApp)> iphone16(
    WidgetTester tester,
    CrossChainTransfer transfer, {
    double textScale = 1,
  }) => open(
    tester,
    transfer,
    size: const Size(393, 852),
    statusBar: 59,
    homeIndicator: 34,
    textScale: textScale,
  );

  Future<(ScrollPosition, TestApp)> iphoneSE(
    WidgetTester tester,
    CrossChainTransfer transfer,
  ) => open(
    tester,
    transfer,
    size: const Size(375, 667),
    statusBar: 20,
    homeIndicator: 0,
  );

  group('on an iPhone 16, the whole page fits with no scroll', () {
    for (final (name, transfer) in [
      // Without a refund address, a row offers to add one.
      ('without a refund address', deposit()),
      ('with a refund address', deposit(refundAddress: refund)),
    ]) {
      testWidgets(name, (tester) async {
        final (position, app) = await iphone16(tester, transfer);

        expect(position.maxScrollExtent, 0);
        expect(qrSize(tester), greaterThanOrEqualTo(140));
        await app.close(tester);
      }, variant: ios);
    }
  });

  testWidgets('on an iPhone 16 on Stellar, the memo and its rule take the '
      'code to its smallest, and the whole panel stays in the first screen', (
    tester,
  ) async {
    final (position, app) = await iphone16(tester, stellar);

    expect(qrSize(tester), smallestCode);
    // Only the bottom margin is left to scroll.
    expect(
      tester
          .getRect(find.byKey(const ValueKey('cross_chain_deposit_share')))
          .bottom,
      lessThanOrEqualTo(852 - 34),
    );
    expect(position.maxScrollExtent, lessThan(66));
    await app.close(tester);
  }, variant: ios);

  testWidgets('after the keyboard shrank the room, the code grows back to '
      'fill it', (tester) async {
    final (_, app) = await iphone16(tester, deposit());
    final full = qrSize(tester);
    expect(full, greaterThan(smallestCode));

    /// A few frames, well under the second of the countdown's tick: the
    /// code follows the keyboard itself, not the next tick.
    Future<void> frames() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    // The keyboard opens, for example for the refund address.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    await frames();
    expect(qrSize(tester), smallestCode);

    tester.view.resetViewInsets();
    await frames();
    // It already grows with the room the keyboard gave back...
    expect(qrSize(tester), greaterThan(smallestCode));
    // ...and fills it once the page settles.
    await app.settle(tester, frames: 40);
    expect(qrSize(tester), full);
    await app.close(tester);
  }, variant: ios);

  testWidgets('on a Pro Max, the QR code takes its largest size', (
    tester,
  ) async {
    final (position, app) = await open(
      tester,
      deposit(refundAddress: refund),
      size: const Size(440, 956),
      statusBar: 62,
      homeIndicator: 34,
    );

    expect(position.maxScrollExtent, 0);
    expect(qrSize(tester), largestCode);
    await app.close(tester);
  }, variant: ios);

  for (final (name, transfer) in [
    ('with a refund address', deposit(refundAddress: refund)),
    ('on Stellar, with the memo', stellar),
  ]) {
    testWidgets('on an iPhone SE $name, the code takes its smallest size, '
        'the page scrolls a little, and the address and the limits stay '
        'in the first screen', (tester) async {
      final (position, app) = await iphoneSE(tester, transfer);

      expect(qrSize(tester), smallestCode);
      expect(position.maxScrollExtent, inInclusiveRange(1, 200));
      expect(
        tester
            .getRect(find.byKey(const ValueKey('cross_chain_deposit_limits')))
            .bottom,
        lessThanOrEqualTo(667),
      );
      await app.close(tester);
    }, variant: ios);
  }

  testWidgets('a large text keeps the code at its smallest and lets the '
      'page scroll', (tester) async {
    final (position, app) = await iphone16(tester, deposit(), textScale: 2);

    expect(position.maxScrollExtent, greaterThan(0));
    expect(qrSize(tester), smallestCode);
    // The address row still shows the start and the end of the address.
    expect(find.text(truncateHashId(evmAddress, length: 6)), findsOneWidget);
    await app.close(tester);
  }, variant: ios);
}
