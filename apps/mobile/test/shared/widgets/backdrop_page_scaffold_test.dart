import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// The page shell of the secondary screens keeps its body at a readable
/// width on a tablet, and the whole width on a phone.
void main() {
  const body = Key('body');
  const action = Key('action');

  Future<void> open(
    WidgetTester tester,
    Size size, {
    double? maxContentWidth,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            Theme(data: AppTheme.darkTheme(context), child: child!),
        home: maxContentWidth == null
            ? const BackdropPageScaffold(
                title: 'Page',
                body: SizedBox.expand(key: body),
                bottomAction: SizedBox(
                  key: action,
                  width: double.infinity,
                  height: 48,
                ),
              )
            : BackdropPageScaffold(
                title: 'Page',
                maxContentWidth: maxContentWidth,
                body: const SizedBox.expand(key: body),
              ),
      ),
    );
    await tester.pump();
  }

  testWidgets('on a phone the body and the action take the whole width', (
    tester,
  ) async {
    await open(tester, const Size(390, 844));

    expect(tester.getRect(find.byKey(body)).width, 390);
    expect(tester.getRect(find.byKey(action)).width, 390 - 40);
  });

  testWidgets('on a tablet the body and the action are centred at the '
      'width of one column', (tester) async {
    await open(tester, const Size(1024, 768));

    final rect = tester.getRect(find.byKey(body));
    expect(rect.width, AdaptiveLayout.singleColumnWidth);
    expect(rect.center.dx, 512);
    expect(
      tester.getRect(find.byKey(action)).width,
      AdaptiveLayout.singleColumnWidth - 40,
    );
  });

  testWidgets('a screen of two columns asks for a wider body', (tester) async {
    await open(
      tester,
      const Size(1376, 1032),
      maxContentWidth: AdaptiveLayout.twoColumnWidth,
    );

    final rect = tester.getRect(find.byKey(body));
    expect(rect.width, AdaptiveLayout.twoColumnWidth);
    expect(rect.center.dx, 688);
  });
}
