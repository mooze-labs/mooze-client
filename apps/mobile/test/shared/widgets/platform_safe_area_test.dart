import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/widgets/platform_safe_area.dart';

/// The safe area of the platform the app draws for: by default iOS keeps
/// only the sides clear and lets the content run under the status bar and
/// the home indicator; Android keeps its bottom and sides clear.
void main() {
  /// The padding the child of a default [PlatformSafeArea] still sees, on
  /// [platform], in a view with a status bar and a home indicator.
  Future<EdgeInsets> paddingLeftOn(
    WidgetTester tester,
    TargetPlatform platform,
  ) async {
    late EdgeInsets padding;
    debugDefaultTargetPlatformOverride = platform;
    try {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.only(top: 47, bottom: 34),
          ),
          child: PlatformSafeArea(
            child: Builder(
              builder: (context) {
                padding = MediaQuery.paddingOf(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    return padding;
  }

  testWidgets('on iOS the content runs under the home indicator', (
    tester,
  ) async {
    final padding = await paddingLeftOn(tester, TargetPlatform.iOS);

    // Not consumed: the child still sees the inset and lays out under it.
    expect(padding.bottom, 34);
    expect(padding.top, 47);
  });

  testWidgets('on Android the bottom is kept clear', (tester) async {
    final padding = await paddingLeftOn(tester, TargetPlatform.android);

    expect(padding.bottom, 0);
    expect(padding.top, 47);
  });
}
