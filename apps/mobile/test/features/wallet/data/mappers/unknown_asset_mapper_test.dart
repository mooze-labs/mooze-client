import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/domain/entities/chain.dart' as v2;
import 'package:mooze_mobile/domain/entities/transaction.dart' as v2;
import 'package:mooze_mobile/features/wallet/data/mappers/v2_transaction_mapper.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../../shared/entities/unknown_asset_test.dart'
    show unknownAssetId;

v2.Transaction _tx({
  String? assetId,
  v2.ChainId chain = v2.ChainId.liquid,
  v2.TransactionDirection direction = v2.TransactionDirection.incoming,
  String? toAssetId,
}) => v2.Transaction(
  id: 'tx1',
  chain: chain,
  direction: direction,
  status: v2.TransactionStatus.confirmed,
  amountSat: 1234,
  feeSat: 0,
  timestamp: DateTime(2026, 11, 22),
  assetId: assetId,
  toAssetId: toAssetId,
);

void main() {
  test('a known asset maps to its money row', () {
    expect(
      legacyTransactionFromV2(_tx(assetId: usdtAssetId))!.asset,
      Asset.usdt,
    );
    expect(
      legacyTransactionFromV2(_tx(chain: v2.ChainId.bitcoin))!.asset,
      Asset.btc,
    );
  });

  test('an unknown asset is never a money row', () {
    expect(legacyTransactionFromV2(_tx(assetId: unknownAssetId)), isNull);
  });

  test('an unknown asset becomes neutral activity, in raw units', () {
    final activity = unknownAssetActivityFromV2(_tx(assetId: unknownAssetId))!;
    expect(activity.assetIdPrefix, '1a2b3c4d');
    expect(activity.amount, BigInt.from(1234));
    expect(activity.incoming, isTrue);
    expect(activity.id, 'tx1');
  });

  test('known assets are not unknown activity', () {
    expect(unknownAssetActivityFromV2(_tx(assetId: usdtAssetId)), isNull);
    expect(unknownAssetActivityFromV2(_tx(chain: v2.ChainId.bitcoin)), isNull);
    expect(unknownAssetActivityFromV2(_tx()), isNull, reason: 'the L-BTC pool');
  });

  test('a swap keeps its row; its unknown leg stays unnamed', () {
    final row = legacyTransactionFromV2(
      _tx(
        assetId: lbtcAssetId,
        direction: v2.TransactionDirection.swap,
        toAssetId: unknownAssetId,
      ),
    )!;
    expect(row.toAsset, isNull);
  });
}
