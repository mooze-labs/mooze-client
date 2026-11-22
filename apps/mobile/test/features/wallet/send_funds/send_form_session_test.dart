import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/detected_amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/prepared_psbt_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_form_session.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/transaction_loading_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/amount_field_send.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';

/// Top-level provider declarations of a Dart source file.
Iterable<String> _declaredProviders(String source) => RegExp(
  r'^final\s+(?:[\w<>?,\s]+\s+)?(\w+Provider)\s*=',
  multiLine: true,
).allMatches(source).map((m) => m.group(1)!);

void main() {
  late WidgetRef ref;
  late ProviderContainer container;

  Future<void> pump(WidgetTester tester) async {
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
  }

  /// Puts a non-default value in every piece of form state.
  void dirty() {
    container.read(addressControllerProvider).text = _address;
    container.read(amountControllerProvider).text = '25400';
    container.read(addressStateProvider.notifier).state =
        'bitcoin:$_address?amount=0.001';
    container.read(amountStateProvider.notifier).state = 25400;
    container.read(formattedAmountProvider.notifier).state = '25.400';
    container.read(maxSendRequestedProvider.notifier).state = true;
    container.read(sendConversionTypeProvider.notifier).state =
        SendConversionType.sats;
    container.read(selectedAssetProvider.notifier).state = Asset.usdt;
    container.read(feeSpeedProvider.notifier).state = FeeSpeed.fast;
    container.read(customFeeRateProvider.notifier).state = 12.5;
    container.read(transactionLoadingProvider.notifier).state = true;
    container.read(preparedPsbtProvider.notifier).state =
        PreparedOnchainBitcoinTransaction(
          destination: _address,
          amount: BigInt.from(25400),
          networkFees: BigInt.from(150),
          drain: true,
        );
    container
        .read(transactionPreparationControllerProvider.notifier)
        .startLoading();
  }

  testWidgets('a full reset puts every piece of form state back to its '
      'default', (tester) async {
    await pump(tester);
    final validation = container.read(sendValidationControllerProvider.notifier);
    dirty();
    expect(container.read(detectedAmountProvider).hasAmount, isTrue);

    resetSendForm(ref);
    await tester.pump();

    expect(container.read(addressControllerProvider).text, isEmpty);
    expect(container.read(amountControllerProvider).text, isEmpty);
    expect(container.read(syncedAddressControllerProvider), isEmpty);
    expect(container.read(addressStateProvider), isEmpty);
    expect(container.read(amountStateProvider), 0);
    expect(container.read(formattedAmountProvider), '0');
    expect(container.read(maxSendRequestedProvider), isFalse);
    expect(container.read(detectedAmountProvider).hasAmount, isFalse);
    expect(container.read(sendConversionTypeProvider), SendConversionType.fiat);
    expect(container.read(selectedAssetProvider), Asset.lbtc);
    expect(container.read(feeSpeedProvider), FeeSpeed.medium);
    expect(container.read(customFeeRateProvider), isNull);
    expect(container.read(transactionLoadingProvider), isFalse);
    expect(container.read(preparedPsbtProvider), isNull);
    expect(
      container.read(transactionPreparationControllerProvider).isLoading,
      isFalse,
    );
    expect(
      container.read(sendValidationControllerProvider.notifier),
      isNot(same(validation)),
    );
  });

  testWidgets('a destination reset keeps the asset, the fee and the unit', (
    tester,
  ) async {
    await pump(tester);
    dirty();

    resetSendForm(ref, scope: SendFormResetScope.destination);
    await tester.pump();

    expect(container.read(addressControllerProvider).text, isEmpty);
    expect(container.read(addressStateProvider), isEmpty);
    expect(container.read(amountStateProvider), 0);
    expect(container.read(maxSendRequestedProvider), isFalse);
    expect(container.read(preparedPsbtProvider), isNull);
    expect(container.read(selectedAssetProvider), Asset.usdt);
    expect(container.read(feeSpeedProvider), FeeSpeed.fast);
    expect(container.read(sendConversionTypeProvider), SendConversionType.sats);
  });

  testWidgets('an amount reset keeps the destination', (tester) async {
    await pump(tester);
    dirty();

    resetSendForm(ref, scope: SendFormResetScope.amount);
    await tester.pump();

    expect(container.read(amountStateProvider), 0);
    expect(container.read(maxSendRequestedProvider), isFalse);
    expect(container.read(preparedPsbtProvider), isNull);
    expect(container.read(addressStateProvider), isNotEmpty);
    expect(container.read(addressControllerProvider).text, _address);
    expect(container.read(selectedAssetProvider), Asset.usdt);
  });

  test('every send-funds provider is either reset or declared as not form '
      'state', () {
    final declared = <String>{};
    final sources = [
      ...Directory('lib/features/wallet/presentation/providers/send_funds')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')),
      File('lib/features/wallet/presentation/widgets/send_funds/amount_field_send.dart'),
    ];
    for (final file in sources) {
      declared.addAll(_declaredProviders(file.readAsStringSync()));
    }
    final known = {
      ...sendFormProviders.keys,
      ...sendFormTextControllers.keys,
      ...notSendFormState,
    };

    expect(declared, isNotEmpty);
    expect(
      declared.difference(known),
      isEmpty,
      reason: 'add each new provider to sendFormProviders, or to '
          'notSendFormState with the reason it is not form state',
    );
    expect(known.difference(declared), isEmpty, reason: 'stale entries');
  });
}
