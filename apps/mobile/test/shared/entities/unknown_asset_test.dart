import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/asset.dart' as domain;
import 'package:mooze_mobile/features/pix/data/mappers/core_pix_mapper.dart';
import 'package:mooze_mobile/features/wallet/data/models/transaction_status_event.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/pending_swaps_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/transaction_status_listener.dart';
import 'package:mooze_mobile/infra/notification/transaction_notifier_impl.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// An issued Liquid asset the wallet does not know.
const unknownAssetId =
    '1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f809';

void main() {
  group('asset lookup', () {
    test('every known id resolves to its asset', () {
      for (final asset in Asset.values) {
        expect(Asset.tryFromId(asset.id), asset);
      }
      for (final asset in domain.Asset.values) {
        expect(domain.Asset.tryFromId(asset.id), asset);
      }
    });

    test('an unknown id is no asset, and never bitcoin', () {
      for (final id in [unknownAssetId, '', 'btc', usdtAssetId.toUpperCase()]) {
        expect(Asset.tryFromId(id), isNull, reason: id);
        expect(domain.Asset.tryFromId(id), isNull, reason: id);
      }
    });
  });

  group('a receive of an unknown asset', () {
    test('is announced with no ticker, so it is dropped', () {
      expect(announcedTicker(unknownAssetId), isNull);
      expect(announcedTicker(lbtcAssetId), 'L-BTC');
    });

    test('shows no confirmation popup', () {
      TransactionStatusEvent event(String assetId) => TransactionStatusEvent(
        transactionId: 'tx',
        assetId: assetId,
        assetTicker: '?',
        amount: BigInt.from(5000),
        confirmedAt: DateTime(2026),
      );
      expect(confirmedAssetOf(event(unknownAssetId)), isNull);
      expect(confirmedAssetOf(event(usdtAssetId)), Asset.usdt);
    });
  });

  test('a Pix deposit in an unknown asset is dropped, not shown as BTC', () {
    PixDepositDto dto(String assetId) => PixDepositDto(
      depositId: 'd1',
      pixKey: 'key',
      assetId: assetId,
      amountInCents: BigInt.from(1000),
      network: 'liquid',
      status: DepositStatusDto.pending,
      createdAtMs: BigInt.zero,
    );
    expect(pixDepositFromDto(dto(unknownAssetId)), isNull);
    expect(pixDepositFromDto(dto(depixAssetId))!.asset, Asset.depix);
  });

  test('a stored pending swap with an unknown asset is dropped', () {
    Map<String, dynamic> json(String to) => {
      'localId': 'l1',
      'fromAsset': btcAssetId,
      'toAsset': to,
      'sentAmount': '1000',
      'estimatedReceivedAmount': '990',
      'phase': PendingSwapPhase.values.first.name,
      'createdAt': 0,
    };
    expect(PendingSwap.fromJson(json(unknownAssetId)), isNull);
    expect(PendingSwap.fromJson(json(lbtcAssetId))!.toAsset, Asset.lbtc);
  });
}
