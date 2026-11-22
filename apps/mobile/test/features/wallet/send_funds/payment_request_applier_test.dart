import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/drain_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_applier.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

const _bitcoin = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';

/// The form check reads balances; these tests only look at the form state.
class _NoValidation extends SendValidationController {
  _NoValidation(super.ref);

  @override
  Future<void> validateTransaction() async {}
}
const _liquid =
    'lq1qqw0j4k82lz2eek432qgm59v9ru4qz436rrlkc7j0hd69nfujhz5z2d4nv620upes7u949hhw2r97vcsvp7e3kkvm9tx0edq6t';

void main() {
  group('PaymentRequestApplier.displayAddress', () {
    test('strips BIP21 scheme and query', () {
      expect(
        PaymentRequestApplier.displayAddress(
          'bitcoin:bc1qxyz?amount=0.5&label=x',
        ),
        'bc1qxyz',
      );
      expect(
        PaymentRequestApplier.displayAddress('liquidnetwork:lq1abc?assetid=1'),
        'lq1abc',
      );
    });

    test('leaves plain addresses untouched', () {
      expect(PaymentRequestApplier.displayAddress('bc1qxyz'), 'bc1qxyz');
      expect(PaymentRequestApplier.displayAddress(''), '');
    });
  });

  group('PaymentRequestApplier.autoSwitchAsset', () {
    late WidgetRef ref;
    late ProviderContainer container;

    /// A send form on [asset] with an amount of 50 000 sats, set with "max"
    /// when [max].
    Future<void> form(
      WidgetTester tester, {
      required Asset asset,
      bool max = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, widgetRef, _) {
              ref = widgetRef;
              return const SizedBox();
            },
          ),
        ),
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
      container.read(selectedAssetProvider.notifier).state = asset;
      container.read(amountStateProvider.notifier).state = 50000;
      container.read(maxSendRequestedProvider.notifier).state = max;
    }

    testWidgets('a pasted address of the other network switches the asset, '
        'and puts the amount and max back to zero', (tester) async {
      for (final (from, address, to) in [
        (Asset.btc, _liquid, Asset.lbtc),
        (Asset.lbtc, _bitcoin, Asset.btc),
      ]) {
        await form(tester, asset: from, max: true);

        PaymentRequestApplier.autoSwitchAsset(ref, address);

        expect(container.read(selectedAssetProvider), to, reason: '$from');
        expect(container.read(amountStateProvider), 0, reason: '$from');
        expect(container.read(maxSendRequestedProvider), isFalse);
      }
    });

    testWidgets('an address of the selected network keeps the amount', (
      tester,
    ) async {
      await form(tester, asset: Asset.btc, max: true);

      PaymentRequestApplier.autoSwitchAsset(ref, _bitcoin);

      expect(container.read(selectedAssetProvider), Asset.btc);
      expect(container.read(amountStateProvider), 50000);
      expect(container.read(maxSendRequestedProvider), isTrue);
    });

    testWidgets('a token keeps its amount: a Liquid address does not '
        'switch it', (tester) async {
      await form(tester, asset: Asset.usdt);

      PaymentRequestApplier.autoSwitchAsset(ref, _liquid);

      expect(container.read(selectedAssetProvider), Asset.usdt);
      expect(container.read(amountStateProvider), 50000);
    });

    testWidgets('a request for another asset resets the typed amount, and '
        'its own amount applies', (tester) async {
      await form(tester, asset: Asset.lbtc, max: true);
      final request = 'liquidnetwork:$_liquid?amount=100&assetid=$usdtAssetId';

      container.read(addressStateProvider.notifier).state = request;
      PaymentRequestApplier.autoSwitchAsset(ref, request);

      expect(container.read(selectedAssetProvider), Asset.usdt);
      expect(container.read(amountStateProvider), 0);
      expect(container.read(maxSendRequestedProvider), isFalse);
      expect(container.read(finalAmountProvider), greaterThan(0));
    });
  });

  group('MAX and payment requests', () {
    late WidgetRef ref;
    late ProviderContainer container;

    /// A BTC send form where the user tapped MAX on a 50 000 sat balance.
    Future<void> maxForm(WidgetTester tester, {Asset asset = Asset.btc}) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sendValidationControllerProvider.overrideWith(_NoValidation.new),
          ],
          child: Consumer(
            builder: (context, widgetRef, _) {
              ref = widgetRef;
              return const SizedBox();
            },
          ),
        ),
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
      container.read(selectedAssetProvider.notifier).state = asset;
      container.read(amountStateProvider.notifier).state = 50000;
      container.read(maxSendRequestedProvider.notifier).state = true;
    }

    testWidgets('a request with an amount, on the same asset, sends exactly '
        'that amount and never the whole balance', (tester) async {
      await maxForm(tester);

      final result = PaymentRequestApplier.apply(
        ref,
        'bitcoin:$_bitcoin?amount=0.001',
      );
      await tester.pump();

      expect(result.isValid, isTrue);
      expect(container.read(selectedAssetProvider), Asset.btc);
      expect(container.read(maxSendRequestedProvider), isFalse);
      expect(container.read(isDrainTransactionProvider), isFalse);
      expect(container.read(finalAmountProvider), 100000);
    });

    testWidgets('a plain address keeps no stale MAX either', (tester) async {
      await maxForm(tester);

      PaymentRequestApplier.apply(ref, _bitcoin);
      await tester.pump();

      expect(container.read(maxSendRequestedProvider), isFalse);
      expect(container.read(isDrainTransactionProvider), isFalse);
    });

    testWidgets('an invalid request applies nothing, MAX included', (
      tester,
    ) async {
      await maxForm(tester);

      final result = PaymentRequestApplier.apply(ref, '   ');
      await tester.pump();

      expect(result.isValid, isFalse);
      expect(container.read(maxSendRequestedProvider), isTrue);
    });

    test('an amount in the request disables drain even if MAX is still set', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(maxSendRequestedProvider.notifier).state = true;
      container.read(amountStateProvider.notifier).state = 50000;
      container.read(addressStateProvider.notifier).state =
          'bitcoin:$_bitcoin?amount=0.001';

      expect(container.read(isDrainTransactionProvider), isFalse);
      expect(container.read(finalAmountProvider), 100000);
    });

    test('MAX on a plain address with no request amount is still a drain', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(maxSendRequestedProvider.notifier).state = true;
      container.read(amountStateProvider.notifier).state = 50000;
      container.read(addressStateProvider.notifier).state = _bitcoin;

      expect(container.read(isDrainTransactionProvider), isTrue);
      expect(container.read(finalAmountProvider), 50000);
    });
  });
}
