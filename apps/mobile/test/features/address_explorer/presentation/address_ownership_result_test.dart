import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/widgets/address_ownership_result.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/pump_app.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  // The user may not recognise an address that takes change: the app never
  // showed it to be paid.
  testWidgets('a change address says so beside its chain', (tester) async {
    for (final (kind, type) in [
      (AddressKind.receive, 'Bitcoin'),
      (AddressKind.change, 'Bitcoin · Troco'),
    ]) {
      final app = await pumpApp(
        tester,
        home: Scaffold(
          body: AddressOwnershipResult(
            match: AddressMatch.owned(
              address: 'bc1q8c6fshw2dlwun7ekn9qwf37cu2rn755upcp6el',
              chain: AddressChain.bitcoin,
              status: AddressStatus.used,
              kind: kind,
              derivationIndex: 0,
            ),
          ),
        ),
      );
      expect(find.text(t.address_ownership_owned_title), findsOneWidget);
      expect(find.text(type), findsOneWidget);
      await app.close(tester);
    }
  });
}
