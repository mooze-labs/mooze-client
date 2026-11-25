import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/cart_item_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/product_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/repositories/merchant_mode_repository.dart';
import 'package:mooze_mobile/features/merchant/presentation/controllers/controllers.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_mode_screen.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/finalizar_venda_button.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/items_list_widget.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/keypad_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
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

/// The products of the user, kept in memory: a new one gets the next id.
class _Shelf extends ProductController {
  _Shelf(this.products);

  final List<ProductEntity> products;
  int _next = 100;

  @override
  Future<List<ProductEntity>> build() async => [...products];

  @override
  Future<void> addProduct(ProductEntity product) async {
    products.add(product.copyWith(id: _next++));
    state = AsyncData([...products]);
  }

  @override
  Future<void> removeProduct(int id) async {
    products.removeWhere((product) => product.id == id);
    state = AsyncData([...products]);
  }
}

/// The guided tour of Merchant Mode, as the other tours: one card per step
/// with "Next", "Got it" at the end and "Skip"; only those buttons go on.
/// The tour does what it shows (a value typed and added, the items, a
/// sample product), and its end takes that away and nothing else.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  final createdAt = DateTime(2026, 11, 1);

  late List<ProductEntity> shelf;

  Finder inCard(String text) => find.descendant(
    of: find.byType(GuidedTourCard),
    matching: find.text(text),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens Merchant Mode on a phone; [seen] marks the tutorial seen before.
  Future<ProviderContainer> open(
    WidgetTester tester, {
    bool seen = false,
    List<ProductEntity> products = const [],
  }) async {
    tester.view.physicalSize = const Size(393 * 3, 852 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      if (seen) 'merchant_tutorial_shown': true,
    });
    shelf = [...products];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          merchantModeRepositoryProvider.overrideWithValue(_Repository()),
          productControllerProvider.overrideWith(() => _Shelf(shelf)),
        ],
        child: wrapForTest(const MerchantModeScreen()),
      ),
    );
    await settle(tester);
    return ProviderScope.containerOf(
      tester.element(find.byType(MerchantModeScreen)),
    );
  }

  MerchantModeScreenState screen(WidgetTester tester) =>
      tester.state<MerchantModeScreenState>(find.byType(MerchantModeScreen));

  int tab(WidgetTester tester) =>
      tester.widget<TabBarView>(find.byType(TabBarView)).controller!.index;

  Future<bool> seen() async =>
      (await SharedPreferences.getInstance()).getBool(
        'merchant_tutorial_shown',
      ) ??
      false;

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text(t.common_next));
    await settle(tester);
  }

  testWidgets('on the first visit, it starts with the welcome, as the other '
      'tours: its place, "Next" and "Skip"', (tester) async {
    await open(tester);

    expect(inCard(t.merchant_welcome_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(1, 9)), findsOneWidget);
    expect(find.text(t.common_next), findsOneWidget);
    expect(find.text(t.guided_tour_skip), findsOneWidget);
  });

  testWidgets('the light goes down to "+" with the tabs standing still, '
      'not a slide toward the items, and keeps the corners of the key', (
    tester,
  ) async {
    await open(tester);
    final pages = tester
        .widget<PageView>(
          find.descendant(
            of: find.byType(TabBarView),
            matching: find.byType(PageView),
          ),
        )
        .controller!;
    var farthest = 0.0;
    pages.addListener(() => farthest = math.max(farthest, pages.offset));

    await next(tester);
    await next(tester);

    expect(inCard(t.merchant_step_add_value_title), findsOneWidget);
    expect(farthest, 0);
    // A light with the corners of the key, not a pill around it.
    final light = tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .singleWhere((p) => p.runtimeType.toString() == 'LightPaintRect');
    expect((light as dynamic).radius, KeypadWidget.keyRadius + 5);
  });

  testWidgets('a tutorial seen before does not start again', (tester) async {
    await open(tester, seen: true);

    expect(inCard(t.merchant_welcome_title), findsNothing);
  });

  testWidgets('it does what it shows, and the end takes all of it away and '
      'marks it seen', (tester) async {
    final container = await open(tester);
    List<CartItemEntity> sale() =>
        container.read(cartControllerProvider).values.toList();

    await next(tester);
    expect(inCard(t.merchant_step_enter_value_title), findsOneWidget);
    expect(screen(tester).valorDigitado, '20.00');

    await next(tester);
    expect(inCard(t.merchant_step_add_value_title), findsOneWidget);
    expect(sale(), isEmpty);

    // "Next" does what "+" would: the value goes to the sale.
    await next(tester);
    expect(inCard(t.merchant_step_items_tab_title), findsOneWidget);
    expect(sale().single.price, 20.0);
    expect(screen(tester).valorDigitado, '0.00');

    await next(tester);
    expect(inCard(t.merchant_step_create_product_title), findsOneWidget);
    expect(tab(tester), 1);

    await next(tester);
    expect(inCard(t.merchant_step_edit_delete_title), findsOneWidget);
    expect(shelf.single.name, t.merchant_default_product_name);
    expect(find.byType(ItemsListWidget), findsOneWidget);

    await next(tester);
    expect(inCard(t.merchant_step_finalize_title), findsOneWidget);
    await next(tester);
    expect(inCard(t.merchant_step_clear_cart_title), findsOneWidget);
    await next(tester);
    expect(inCard(t.merchant_tutorial_done_title), findsOneWidget);
    expect(find.text(t.guided_tour_progress(9, 9)), findsOneWidget);

    await tester.tap(find.text(t.common_understood));
    await settle(tester);

    expect(inCard(t.merchant_tutorial_done_title), findsNothing);
    expect(await seen(), isTrue);
    expect(sale(), isEmpty);
    expect(shelf, isEmpty);
    expect(tab(tester), 0);
    expect(screen(tester).valorDigitado, '0.00');
  });

  testWidgets('only the buttons go on: a tap on "+" in the light adds '
      'nothing and keeps the step', (tester) async {
    final container = await open(tester);
    await next(tester);
    await next(tester);
    expect(inCard(t.merchant_step_add_value_title), findsOneWidget);

    await tester.tapAt(tester.getCenter(find.byIcon(Icons.add_rounded).last));
    await tester.tapAt(const Offset(200, 600));
    await settle(tester);

    expect(inCard(t.merchant_step_add_value_title), findsOneWidget);
    expect(container.read(cartControllerProvider), isEmpty);
  });

  testWidgets('"Skip" halfway takes away what the tour did, and marks it '
      'seen', (tester) async {
    final container = await open(tester);
    for (var i = 0; i < 5; i++) {
      await next(tester);
    }
    expect(inCard(t.merchant_step_edit_delete_title), findsOneWidget);
    expect(shelf, isNotEmpty);

    await tester.tap(find.text(t.guided_tour_skip));
    await settle(tester);

    expect(await seen(), isTrue);
    expect(container.read(cartControllerProvider), isEmpty);
    expect(shelf, isEmpty);
    expect(tab(tester), 0);
  });

  testWidgets('"?" in the header shows it again, and goes while it shows; '
      'the end leaves the sale, the products and the value of the user', (
    tester,
  ) async {
    // A product of the user named as the sample, at its price: still not
    // the sample.
    final mine = ProductEntity(
      id: 7,
      name: t.merchant_default_product_name,
      price: 21,
      createdAt: createdAt,
    );
    final container = await open(tester, seen: true, products: [mine]);
    container
        .read(cartControllerProvider.notifier)
        .updateQuantity(1, 'Café coado', 6.5, true);
    // R\$ 3,00 typed on the keypad.
    for (final digit in ['3', '0', '0']) {
      await tester.tap(
        find.descendant(
          of: find.byType(KeypadWidget),
          matching: find.text(digit),
        ),
      );
    }
    await settle(tester);
    expect(screen(tester).valorDigitado, '3.00');

    await tester.tap(find.byTooltip(t.guided_tour_show_again));
    await settle(tester);
    expect(inCard(t.merchant_welcome_title), findsOneWidget);
    expect(find.byTooltip(t.guided_tour_show_again), findsNothing);

    for (var i = 0; i < 8; i++) {
      await next(tester);
    }
    await tester.tap(find.text(t.common_understood));
    await settle(tester);

    final sale = container.read(cartControllerProvider).values.toList();
    expect(sale.single.name, 'Café coado');
    expect(shelf, [mine]);
    expect(screen(tester).valorDigitado, '3.00');
    expect(find.byTooltip(t.guided_tour_show_again), findsOneWidget);
  });

  testWidgets('a page over the screen, as the exit, closes it unseen and '
      'takes away what it did', (tester) async {
    final container = await open(tester);
    for (var i = 0; i < 5; i++) {
      await next(tester);
    }
    expect(shelf, isNotEmpty);

    Navigator.of(
      tester.element(find.byType(FinalizarVendaButton)),
    ).push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await settle(tester);

    expect(inCard(t.merchant_step_edit_delete_title), findsNothing);
    expect(find.text(t.guided_tour_skip), findsNothing);
    expect(await seen(), isFalse);
    expect(container.read(cartControllerProvider), isEmpty);
    expect(shelf, isEmpty);
  });
}
