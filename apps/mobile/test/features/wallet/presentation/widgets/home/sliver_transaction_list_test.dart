import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_extra_colors.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';

import '../../../../../shared/test_app.dart';

/// [perDay] rows on each of [days] days of 2025, newest first, of every
/// kind of row: received, sent, a swap, and a replaced send.
List<Transaction> _transactions({required int days, required int perDay}) => [
  for (var d = 0; d < days; d++)
    for (var i = 0; i < perDay; i++)
      switch (i % 4) {
        2 => Transaction(
          id: 'swap-$d-$i',
          amount: BigInt.from(113500),
          blockchain: Blockchain.liquid,
          asset: Asset.lbtc,
          type: TransactionType.swap,
          status: TransactionStatus.confirmed,
          createdAt: DateTime(2025, 6, 20 - d, 22, -20 * i),
          fromAsset: Asset.depix,
          toAsset: Asset.lbtc,
          sentAmount: BigInt.from(500000000),
          receivedAmount: BigInt.from(113500),
        ),
        _ => Transaction(
          id: 'tx-$d-$i',
          amount: BigInt.from(1000 + i),
          blockchain: Blockchain.liquid,
          asset: i.isEven ? Asset.lbtc : Asset.btc,
          type: i.isEven ? TransactionType.receive : TransactionType.send,
          status: i % 4 == 3
              ? TransactionStatus.replaced
              : TransactionStatus.confirmed,
          createdAt: DateTime(2025, 6, 20 - d, 22, -20 * i),
        ),
      },
];

const _padding = EdgeInsets.all(20);

/// The list as the history drew it before: a column of headers and glass
/// panels in a scroll view.
Widget _column(List<Transaction> transactions, ScrollController controller) =>
    SingleChildScrollView(
      controller: controller,
      padding: _padding,
      child: SuccessfulTransactionList(
        transactions: transactions,
        isVisible: false,
        glass: true,
      ),
    );

/// The same list as a lazy sliver.
Widget _sliver(List<Transaction> transactions, ScrollController controller) =>
    CustomScrollView(
      controller: controller,
      slivers: [
        SliverPadding(
          padding: _padding,
          sliver: SliverTransactionList(
            items: transactionListItems(transactions),
            isVisible: false,
          ),
        ),
      ],
    );

/// Renders [list] scrolled by [offset] and returns its pixels.
Future<Uint8List> _pixels(
  WidgetTester tester,
  Widget Function(List<Transaction>, ScrollController) list,
  List<Transaction> transactions, {
  required ThemeData theme,
  double offset = 0,
}) async {
  final boundary = GlobalKey();
  final controller = ScrollController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: testLocale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme,
        home: Scaffold(
          body: RepaintBoundary(
            key: boundary,
            child: list(transactions, controller),
          ),
        ),
      ),
    ),
  );
  // The asset icons load off the test clock.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
  controller.jumpTo(offset);
  await tester.pumpAndSettle();

  final render = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(boundary),
  );
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// The largest difference of one color channel between [a] and [b].
int _maxDifference(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var max = 0;
  for (var i = 0; i < a.length; i++) {
    final difference = (a[i] - b[i]).abs();
    if (difference > max) max = difference;
  }
  return max;
}

/// The difference allowed between the two renders of short days, in color
/// levels.
///
/// The column draws all the rows of a panel in one layer, the sliver draws
/// each row in its own layer: the engine can rasterize the same icon a few
/// levels apart in each. A change of the look, such as a missing rim, a
/// shifted row or another glass tone, is tens of levels.
const _rasterNoise = 8;

/// The difference allowed in a panel taller than the screen, in color
/// levels: its ends are estimated, which moves its soft gradients by one
/// level at most. Its top at the first built row, for example, moves them
/// by three or four.
const _estimateNoise = 1;

void main() {
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(400, 900);
    view.devicePixelRatio = 1;
  });

  tearDown(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  final themes = {
    'dark': ThemeData.dark().copyWith(extensions: const [AppExtraColors.dark]),
    'light': ThemeData.light().copyWith(
      extensions: const [AppExtraColors.light],
    ),
  };

  group('The lazy history list looks like the column it replaced', () {
    for (final MapEntry(key: name, value: theme) in themes.entries) {
      testWidgets('short days, $name', (tester) async {
        final transactions = _transactions(days: 4, perDay: 3);
        final before = await _pixels(
          tester,
          _column,
          transactions,
          theme: theme,
        );
        final after = await _pixels(
          tester,
          _sliver,
          transactions,
          theme: theme,
        );
        expect(_maxDifference(before, after), lessThanOrEqualTo(_rasterNoise));
      });

      testWidgets('a day taller than the screen, scrolled into it, $name', (
        tester,
      ) async {
        // The panel of the first day runs past the screen and past the
        // built rows at both ends.
        final transactions = _transactions(days: 2, perDay: 30);
        final before = await _pixels(
          tester,
          _column,
          transactions,
          theme: theme,
          offset: 400,
        );
        final after = await _pixels(
          tester,
          _sliver,
          transactions,
          theme: theme,
          offset: 400,
        );
        for (final end in ['tx-0-0', 'tx-0-29']) {
          expect(find.byKey(ValueKey(end), skipOffstage: false), findsNothing);
        }
        expect(
          _maxDifference(before, after),
          lessThanOrEqualTo(_estimateNoise),
        );
      });
    }
  });

  testWidgets('the rows at the ends of a panel clip to its round corners', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: wrapForTest(
          Scaffold(
            body: _sliver(
              _transactions(days: 1, perDay: 3),
              ScrollController(),
            ),
          ),
        ),
      ),
    );

    // The clip of a row, which bounds its ink as the panel did.
    BorderRadiusGeometry? clipOf(String id) {
      final clips = find.ancestor(
        of: find.byKey(ValueKey(id)),
        matching: find.byType(ClipRRect),
      );
      if (clips.evaluate().isEmpty) return null;
      return tester.widget<ClipRRect>(clips.first).borderRadius;
    }

    const corners = AppSurfaces.panelRadius;
    expect(
      clipOf('tx-0-0'),
      BorderRadius.only(topLeft: corners.topLeft, topRight: corners.topRight),
    );
    expect(clipOf('tx-0-1'), isNull);
    expect(
      clipOf('swap-0-2'),
      BorderRadius.only(
        bottomLeft: corners.bottomLeft,
        bottomRight: corners.bottomRight,
      ),
    );
  });

  testWidgets('the rows read the tone of the glass', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: wrapForTest(
          Scaffold(
            body: _sliver(
              _transactions(days: 1, perDay: 2),
              ScrollController(),
            ),
          ),
        ),
      ),
    );

    final row = tester.element(find.byType(HomeTransactionItem).first);
    final tone = GlassPanel.maybeToneOf(row);
    expect(tone, isNotNull);
    expect(tone, isNot(AppSurfaces.panel(row).color));
  });
}
