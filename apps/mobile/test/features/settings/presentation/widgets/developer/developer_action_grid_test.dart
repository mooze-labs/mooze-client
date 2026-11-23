import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/developer/developer_action_grid.dart';

import '../../../../../support/pump_app.dart';

void main() {
  Widget grid({VoidCallback? onForceCrash}) => Scaffold(
    body: SingleChildScrollView(
      child: DeveloperActionGrid(
        activeOperation: null,
        onSync: () {},
        onFullSync: () {},
        onRescan: () {},
        onViewLogs: () {},
        onExportLogs: () {},
        onClearLogs: () {},
        onForceCrash: onForceCrash,
      ),
    ),
  );

  testWidgets('the crash row shows only when the screen offers it', (
    tester,
  ) async {
    final app = await pumpApp(tester, home: grid());
    await app.settle(tester);

    expect(find.text('Forçar uma falha'), findsNothing);
    await app.close(tester);
  });

  testWidgets('the crash row throws through the callback it is given', (
    tester,
  ) async {
    var forced = 0;
    final app = await pumpApp(tester, home: grid(onForceCrash: () => forced++));
    await app.settle(tester);

    await tester.ensureVisible(find.text('Forçar uma falha'));
    await tester.tap(find.text('Forçar uma falha'));
    await tester.pump();

    expect(forced, 1);
    await app.close(tester);
  });
}
