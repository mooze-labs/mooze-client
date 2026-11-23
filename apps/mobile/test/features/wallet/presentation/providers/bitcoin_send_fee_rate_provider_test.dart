import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/features/wallet/data/providers/wallet_backend_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/data/services/bitcoin_fee_service.dart';
import 'package:mooze_mobile/features/wallet/domain/interfaces/fee_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_network_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../support/fake_wallet.dart';
import '../../../swap/presentation/fixed_fee_provider.dart';

/// A fee source that is down.
class _NoFees implements FeeProvider {
  @override
  String get providerName => 'none';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async => null;
}

void main() {
  late FixedFeeProvider fees;

  ProviderContainer container({
    Asset asset = Asset.btc,
    PaymentNetwork network = PaymentNetwork.bitcoin,
    FeeProvider? source,
  }) {
    fees = FixedFeeProvider();
    final container = ProviderContainer(
      overrides: [
        selectedAssetProvider.overrideWith((ref) => asset),
        selectedNetworkProvider.overrideWithValue(network),
        bitcoinFeeServiceProvider.overrideWithValue(
          BitcoinFeeService(providers: [source ?? fees]),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('each speed sends at its rate', () async {
    final c = container();

    for (final (speed, rate) in [
      (FeeSpeed.low, 2),
      (FeeSpeed.medium, 5),
      (FeeSpeed.fast, 9),
    ]) {
      c.read(feeSpeedProvider.notifier).state = speed;
      expect(await c.read(bitcoinSendFeeRateProvider.future), rate);
    }
  });

  test('a custom rate replaces the speed, with no fee lookup', () async {
    final c = container();
    c.read(feeSpeedProvider.notifier).state = FeeSpeed.fast;

    c.read(customFeeRateProvider.notifier).state = 14;

    expect(await c.read(bitcoinSendFeeRateProvider.future), 14);
    expect(fees.fetches, 0);
  });

  test('a custom rate keeps its tenths', () async {
    final c = container();

    c.read(customFeeRateProvider.notifier).state = 0.5;

    expect(await c.read(bitcoinSendFeeRateProvider.future), 0.5);
  });

  test('clearing the custom rate goes back to the speed', () async {
    final c = container();
    c.read(customFeeRateProvider.notifier).state = 14;
    expect(await c.read(bitcoinSendFeeRateProvider.future), 14);

    c.read(customFeeRateProvider.notifier).state = null;

    expect(await c.read(bitcoinSendFeeRateProvider.future), 5);
  });

  test('other sends leave the rate to the wallet', () async {
    for (final (asset, network) in [
      (Asset.lbtc, PaymentNetwork.liquid),
      (Asset.btc, PaymentNetwork.liquid),
      (Asset.usdt, PaymentNetwork.liquid),
    ]) {
      final c = container(asset: asset, network: network);
      c.read(customFeeRateProvider.notifier).state = 14;

      expect(await c.read(bitcoinSendFeeRateProvider.future), isNull);
    }
  });

  // The wallet used to get a null rate here and build at BDK's 1 sat/vB.
  test('without fee rates there is no rate, so nothing is built', () async {
    final c = container(source: _NoFees());

    await expectLater(
      c.read(bitcoinSendFeeRateProvider.future),
      throwsA(isA<BitcoinFeeUnavailable>()),
    );
  });

  test('without fee rates, a custom rate still applies', () async {
    final c = container(source: _NoFees());

    c.read(customFeeRateProvider.notifier).state = 4;

    expect(await c.read(bitcoinSendFeeRateProvider.future), 4);
  });

  test('the speeds share one fetch of the rates', () async {
    final c = container();

    for (final speed in [FeeSpeed.low, FeeSpeed.fast, FeeSpeed.medium]) {
      c.read(feeSpeedProvider.notifier).state = speed;
      await c.read(bitcoinSendFeeRateProvider.future);
    }

    expect(fees.fetches, 1);
  });

  test('rates that failed to load are asked again once invalidated', () async {
    final source = _Flaky();
    final c = container(source: source);
    await expectLater(
      c.read(bitcoinSendFeeRateProvider.future),
      throwsA(isA<BitcoinFeeUnavailable>()),
    );

    source.up = true;
    c.invalidate(bitcoinSendFeeEstimateProvider);

    expect(await c.read(bitcoinSendFeeRateProvider.future), 5);
  });

  group('the wallet backend', () {
    late FakeWallet wallet;

    setUp(() async => wallet = await FakeWallet.connect());
    tearDown(() => wallet.dispose());

    /// Blockstream and BitGo down, then the wallet's own backend, as the
    /// app chains them.
    ProviderContainer behindPublicApisDown() {
      final c = ProviderContainer(
        overrides: [
          selectedAssetProvider.overrideWith((ref) => Asset.btc),
          selectedNetworkProvider.overrideWithValue(PaymentNetwork.bitcoin),
          bitcoinFeeServiceProvider.overrideWithValue(
            BitcoinFeeService(
              providers: [
                _NoFees(),
                _Broken(),
                WalletBackendFeeProvider(() => wallet.bitcoin),
              ],
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('gives the rates when both public fee APIs fail', () async {
      wallet.core.returns(
        #bitcoinFeeRates,
        BitcoinFeeRatesDto(
          lowSatPerVbyte: BigInt.from(3),
          mediumSatPerVbyte: BigInt.from(7),
          fastSatPerVbyte: BigInt.from(12),
        ),
      );
      final c = behindPublicApisDown();

      for (final (speed, rate) in [
        (FeeSpeed.low, 3),
        (FeeSpeed.medium, 7),
        (FeeSpeed.fast, 12),
      ]) {
        c.read(feeSpeedProvider.notifier).state = speed;
        expect(await c.read(bitcoinSendFeeRateProvider.future), rate);
      }
      expect(wallet.core.count(#bitcoinFeeRates), 1);
    });

    test('down too leaves no rate', () async {
      wallet.core.fails(#bitcoinFeeRates, CoreErrorKind.network);
      final c = behindPublicApisDown();

      await expectLater(
        c.read(bitcoinSendFeeRateProvider.future),
        throwsA(isA<BitcoinFeeUnavailable>()),
      );
      expect(wallet.core.count(#bitcoinFeeRates), 1);
    });

    test(
      'is the last source of the app, after Blockstream and BitGo',
      () async {
        wallet.core.returns(
          #bitcoinFeeRates,
          BitcoinFeeRatesDto(
            lowSatPerVbyte: BigInt.from(4),
            mediumSatPerVbyte: BigInt.from(8),
            fastSatPerVbyte: BigInt.from(15),
          ),
        );
        // No network: the public fee APIs cannot answer.
        final estimate = await HttpOverrides.runWithHttpOverrides(() {
          final c = ProviderContainer(
            overrides: [
              v2.bitcoinWalletServiceProvider.overrideWithValue(wallet.bitcoin),
            ],
          );
          addTearDown(c.dispose);
          return c.read(bitcoinFeeServiceProvider).fetchFeeEstimate();
        }, _Offline());

        expect(
          (
            estimate!.lowFeeSatPerVByte,
            estimate.mediumFeeSatPerVByte,
            estimate.fastFeeSatPerVByte,
          ),
          (4, 8, 15),
        );
        expect(wallet.core.count(#bitcoinFeeRates), 1);
      },
    );

    test('is not asked while a public API answers', () async {
      final c = ProviderContainer(
        overrides: [
          selectedAssetProvider.overrideWith((ref) => Asset.btc),
          selectedNetworkProvider.overrideWithValue(PaymentNetwork.bitcoin),
          bitcoinFeeServiceProvider.overrideWithValue(
            BitcoinFeeService(
              providers: [
                _NoFees(),
                FixedFeeProvider(),
                WalletBackendFeeProvider(() => wallet.bitcoin),
              ],
            ),
          ),
        ],
      );
      addTearDown(c.dispose);

      expect(await c.read(bitcoinSendFeeRateProvider.future), 5);
      expect(wallet.core.count(#bitcoinFeeRates), 0);
    });
  });
}

/// A fee source that throws, as a parse error of a changed API.
class _Broken implements FeeProvider {
  @override
  String get providerName => 'broken';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async =>
      throw const FormatException('unexpected body');
}

/// A fee source that is down until [up].
class _Flaky implements FeeProvider {
  bool up = false;

  @override
  String get providerName => 'flaky';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async =>
      up ? fixedBitcoinFees() : null;
}

/// A device with no network.
class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw const SocketException('offline');
}
