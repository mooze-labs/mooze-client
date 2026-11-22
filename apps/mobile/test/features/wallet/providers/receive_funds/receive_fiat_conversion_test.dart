import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/asset_selector_receive.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/selected_receive_network_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../support/fake_clock.dart';
import '../../../../support/fake_prices.dart';

/// A fiat amount typed on the receive screen converts only with a fresh
/// quote, as on the send screen.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ReceiveValidationState> validate(
    Override prices, {
    required Asset asset,
    required double amount,
    required AmountDisplayMode mode,
  }) async {
    final c = ProviderContainer(
      overrides: [
        clockProvider.overrideWithValue(FakeClock()),
        prices,
        selectedReceiveAssetProvider.overrideWith((ref) => asset),
        selectedReceiveNetworkProvider.overrideWith(
          (ref) => NetworkType.liquid,
        ),
      ],
    );
    addTearDown(c.dispose);
    // The controller validates once on its own as it starts.
    c.read(receiveValidationControllerProvider);
    await pumpEventQueue();
    c
        .read(receiveValidationControllerProvider.notifier)
        .validateAmount(amount, mode);
    await pumpEventQueue();
    return c.read(receiveValidationControllerProvider);
  }

  test('with a fresh quote, a fiat amount converts', () async {
    final state = await validate(
      seededPrices({Asset.btc: 500000}),
      asset: Asset.lbtc,
      amount: 100,
      mode: AmountDisplayMode.fiat,
    );
    expect(state.amountError, isNull);
    expect(state.isValid, isTrue);
  });

  test('with a quote six minutes old, the prices are unavailable', () async {
    final state = await validate(
      seededPrices({
        Asset.btc: 500000,
      }, fetchedAt: pricesNow.subtract(const Duration(minutes: 6))),
      asset: Asset.lbtc,
      amount: 100,
      mode: AmountDisplayMode.fiat,
    );
    expect(state.amountError, contains('Serviços de preço indisponíveis'));
    expect(state.isValid, isFalse);
  });

  test('another asset needs fresh quotes for it and for BTC, never a fixed '
      'rate', () async {
    final stale = await validate(
      seededPrices({Asset.btc: 500000}),
      asset: Asset.usdt,
      amount: 10,
      mode: AmountDisplayMode.selectedAsset,
    );
    expect(stale.amountError, contains('Serviços de preço indisponíveis'));

    final fresh = await validate(
      seededPrices({Asset.btc: 500000, Asset.usdt: 5.4}),
      asset: Asset.usdt,
      amount: 10,
      mode: AmountDisplayMode.selectedAsset,
    );
    expect(fresh.amountError, isNull);
  });
}
