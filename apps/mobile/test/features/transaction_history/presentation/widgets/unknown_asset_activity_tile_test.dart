import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/unknown_asset_activity_tile.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/unknown_asset_activity.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../../shared/entities/unknown_asset_test.dart'
    show unknownAssetId;

void main() {
  testWidgets('an unknown asset reads as unknown, in raw units, without fiat', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: UnknownAssetActivityTile(
            activity: UnknownAssetActivity(
              id: 'tx1',
              assetId: unknownAssetId,
              amount: BigInt.from(1234),
              incoming: true,
              pending: false,
              timestamp: DateTime(2026, 11, 22),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Unknown asset · 1a2b3c4d'), findsOneWidget);
    expect(find.text('+1234 units'), findsOneWidget);
    for (final money in ['BTC', 'L-BTC', 'sats', r'$', 'R\$']) {
      expect(find.textContaining(money), findsNothing, reason: money);
    }
  });
}
