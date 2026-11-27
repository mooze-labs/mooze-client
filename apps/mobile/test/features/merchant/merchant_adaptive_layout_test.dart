import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/product_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/repositories/merchant_mode_repository.dart';
import 'package:mooze_mobile/features/merchant/presentation/controllers/controllers.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_mode_screen.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/keypad_widget.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/shared/utils/result.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/test_app.dart';

class _Repository implements MerchantModeRepository {
  @override
  Future<Result<bool>> isMerchantModeActive() async => Success(true);

  @override
  Future<Result<void>> setMerchantModeActive(
    bool active, {
    String origin = '/home',
  }) async => Success(null);

  @override
  Future<Result<String>> getMerchantModeOrigin() async => Success('/home');

  @override
  Future<Result<void>> clearMerchantMode() async => Success(null);
}

class _EmptyShelf extends ProductController {
  @override
  Future<List<ProductEntity>> build() async => [];
}

/// The keypad of the merchant mode takes the width of a phone, and keeps
/// the width of a form on a tablet, centred, instead of stretching.
void main() {
  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'merchant_tutorial_shown': true});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          merchantModeRepositoryProvider.overrideWithValue(_Repository()),
          productControllerProvider.overrideWith(_EmptyShelf.new),
        ],
        child: wrapForTest(const MerchantModeScreen()),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('on a phone the keypad takes the whole width', (tester) async {
    await open(tester, const Size(393, 852));

    expect(tester.getRect(find.byType(KeypadWidget)).width, 393);
  });

  testWidgets('on a tablet the keypad keeps the width of a form, centred', (
    tester,
  ) async {
    await open(tester, const Size(1376, 1032));

    final rect = tester.getRect(find.byType(KeypadWidget));
    expect(
      rect.width,
      AdaptiveLayout.formWidth + AdaptiveLayout.phoneGutter * 2,
    );
    expect(rect.center.dx, 688);
  });
}
