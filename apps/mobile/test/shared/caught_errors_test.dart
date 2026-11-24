import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/wallet/data/services/bitcoin_fee_service.dart';
import 'package:mooze_mobile/features/wallet/domain/interfaces/fee_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/transaction_status_listener.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/cancellation_token.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/key_management/pin/pin_lockout.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/services/price_cache_service.dart';
import 'package:mooze_mobile/shared/prices/models/timed_price.dart';
import 'package:mooze_mobile/shared/prices/services/hybrid_price_service.dart';
import 'package:mooze_mobile/shared/prices/services/price_history_cache_service.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/shared/utils/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/log_capture.dart';

/// Errors that a money path handles itself: what happens instead, and the
/// log line that says so.
void main() {
  group('a cancellation listener that throws', () {
    test('does not keep the others from hearing it, and is logged', () async {
      final token = CancellationToken();
      final heard = <String>[];
      token.onCancel(() => heard.add('first'));
      token.onCancel(() => throw StateError('listener bug'));
      token.onCancel(() => heard.add('last'));
      final logs = LogCapture();

      token.cancel();

      expect(heard, ['first', 'last']);
      final [entry] = await logs.of(
        'CancellationToken',
        level: LogLevel.warning,
      );
      expect(entry.error, contains('listener bug'));
    });
  });

  group('an unreadable PIN lockout record', () {
    test('is a hard lock, and is logged', () async {
      final logs = LogCapture();

      final lockout = PinLockout.decode('{"failures": "three"}');

      expect(lockout.hardLocked, isTrue);
      expect(lockout.failures, pinHardLockFailures);
      final [entry] = await logs.of('PinLockout', level: LogLevel.warning);
      expect(entry.message, contains('hard lock'));
    });
  });

  group('an unreadable cached price', () {
    test('is dropped, never used, and is logged', () async {
      final key = 'cached_price_${Asset.btc.id}_${Currency.brl.name}';
      SharedPreferences.setMockInitialValues({key: 'not json'});
      final logs = LogCapture();

      final cached = await PriceCacheService()
          .getCachedPrice(Asset.btc, Currency.brl)
          .run();

      expect(cached.getRight().toNullable()!.isNone(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(key), isFalse);
      expect(await logs.of('PriceCache', level: LogLevel.debug), hasLength(1));
    });

    test('is dropped by the clean-up, and is logged', () async {
      final key = 'cached_price_${Asset.btc.id}_${Currency.usd.name}';
      SharedPreferences.setMockInitialValues({key: '{"price": "x"}'});
      final logs = LogCapture();

      await PriceCacheService().cleanExpiredCache().run();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(key), isFalse);
      expect(await logs.of('PriceCache', level: LogLevel.debug), hasLength(1));
    });

    test('history is dropped, and is logged', () async {
      SharedPreferences.setMockInitialValues({
        'cached_price_history_btc': 'not json',
      });
      final logs = LogCapture();

      final read = await PriceHistoryCacheService()
          .readAll(now: DateTime.utc(2026), maxAge: const Duration(days: 1))
          .run();

      expect(read.getRight().toNullable(), isEmpty);
      expect(
        await logs.of('PriceHistoryCache', level: LogLevel.debug),
        hasLength(1),
      );
    });
  });

  group('a price source that throws', () {
    test('leaves the asset without a fresh quote, and is logged', () async {
      SharedPreferences.setMockInitialValues({});
      final c = ProviderContainer(
        overrides: [
          priceQuoteSourceProvider.overrideWithValue(
            (_, _) => _ThrowingPrices(),
          ),
        ],
      );
      addTearDown(c.dispose);
      final logs = LogCapture();

      c.read(priceQuotesProvider);
      await c.read(priceQuotesProvider.notifier).waitFirstReady();
      await c.read(priceQuotesProvider.notifier).refresh();

      expect(c.read(priceQuotesProvider).quoteFor(Asset.btc), isNull);
      final failed = await logs.of('PriceQuotes', level: LogLevel.warning);
      expect(
        failed.map((e) => e.message),
        contains('quote of ${Asset.btc.ticker} failed'),
      );
    });
  });

  group('a fee source that fails', () {
    test('is logged, and the next source answers', () async {
      final logs = LogCapture();
      final service = BitcoinFeeService(
        providers: [_FailingFees(), _FixedFees()],
      );

      final estimate = await service.fetchFeeEstimate();

      expect(estimate?.mediumFeeSatPerVByte, 3);
      final [entry] = await logs.of(
        'BitcoinFeeService',
        level: LogLevel.warning,
      );
      expect(entry.message, 'fee source Failing failed');
    });
  });

  group('the merchant mode check of the confirmation modal', () {
    test('reads the stored mode', () async {
      expect(
        await isMerchantModeActive(() async => const Success(true)),
        isTrue,
      );
      expect(
        await isMerchantModeActive(() async => const Success(false)),
        isFalse,
      );
    });

    test('reads a failure as off, and logs it', () async {
      final logs = LogCapture();

      final active = await isMerchantModeActive(
        () async => const Failure<bool>('storage unavailable'),
      );

      expect(active, isFalse);
      final [entry] = await logs.of(
        'TransactionStatusListener',
        level: LogLevel.warning,
      );
      expect(entry.message, 'merchant mode unreadable');
      expect(entry.error, 'storage unavailable');
    });

    test('reads a throw as off, and logs it', () async {
      final logs = LogCapture();

      final active = await isMerchantModeActive(
        () async => throw StateError('provider failed'),
      );

      expect(active, isFalse);
      final [entry] = await logs.of(
        'TransactionStatusListener',
        level: LogLevel.warning,
      );
      expect(entry.error, contains('provider failed'));
    });
  });
}

class _FailingFees implements FeeProvider {
  @override
  String get providerName => 'Failing';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async =>
      throw StateError('connection refused');
}

class _FixedFees implements FeeProvider {
  @override
  String get providerName => 'Fixed';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async => BitcoinFeeEstimate(
    lowFeeSatPerVByte: 1,
    mediumFeeSatPerVByte: 3,
    fastFeeSatPerVByte: 5,
    feeByBlockTarget: const {},
  );
}

class _ThrowingPrices implements PriceQuoteSource {
  @override
  TaskEither<String, Option<TimedPrice>> getCoinQuote(
    Asset asset, {
    Currency? optionalCurrency,
  }) => throw StateError('rate limited');
}
