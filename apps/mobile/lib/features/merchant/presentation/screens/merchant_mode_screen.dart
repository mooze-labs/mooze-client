import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:flutter/scheduler.dart';
import 'package:mooze_mobile/shared/utils/error_message.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/cart_item_entity.dart';
import 'package:mooze_mobile/features/merchant/domain/entities/product_entity.dart';
import 'package:mooze_mobile/features/merchant/presentation/controllers/controllers.dart';
import 'package:mooze_mobile/features/merchant/presentation/screens/merchant_charge_screen.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/add_edit_item_modal.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/items_list_widget.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/keypad_widget.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_confirm_dialog.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_flow_scaffold.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_header_widget.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/merchant_segmented_tabs.dart';
import 'package:mooze_mobile/features/merchant/presentation/widgets/finalizar_venda_button.dart';
import 'package:mooze_mobile/features/merchant/presentation/services/merchant_tutorial_service.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/shared/user/providers/levels_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';

/// Merchant Mode Screen (Presentation Layer)
///
/// The main screen for merchant mode - allows businesses to create charges
/// and accept payments from customers.
///
/// The screen is a small point of sale on the app backdrop: a glass header
/// with the sale total as the hero, a glass switch between the keypad and
/// the product list, and the "Finish sale" button pinned at the bottom.
class MerchantModeScreen extends ConsumerStatefulWidget {
  final String? origin;

  const MerchantModeScreen({super.key, this.origin});

  @override
  ConsumerState<MerchantModeScreen> createState() => MerchantModeScreenState();
}

class MerchantModeScreenState extends ConsumerState<MerchantModeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String valorDigitado = '0.00';

  // Caps the typed value at R$ 9.999,99 (six cent-digits). Pix transactions
  // are limited to R$ 3.000,00, so a higher input has no real-world meaning.
  static const double _kMaxKeypadValue = 9999.99;

  // GlobalKeys
  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _valorTotalKey = GlobalKey();
  final GlobalKey _valorInputKey = GlobalKey();
  final GlobalKey _addButtonKey = GlobalKey();
  final GlobalKey _itemsTabKey = GlobalKey();
  final GlobalKey _addProductButtonKey = GlobalKey();
  final GlobalKey _adicionarModalButtonKey = GlobalKey();
  final GlobalKey _firstProductKey = GlobalKey();
  final GlobalKey _finalizarVendaKey = GlobalKey();
  final GlobalKey _limparKey = GlobalKey();

  final _tutorialService = MerchantTutorialService();

  /// The guided tour of the screen, while it shows.
  GuidedTour? _tour;
  bool _touring = false;

  /// What the tour puts on the screen to show it, so that its end takes
  /// away that and nothing else: the value typed and the tab open before
  /// it, the line it adds to the sale, and the sample product it creates.
  String _typedBeforeTour = '0.00';
  int _tabBeforeTour = 0;
  int? _tourLineId;
  int? _tourProductId;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);

    // Mark that we're in merchant mode
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Activate merchant mode using Clean Architecture use case
      final activateUseCase = ref.read(activateMerchantModeUseCaseProvider);
      final originRoute = widget.origin ?? '/home';
      await activateUseCase(origin: originRoute);

      final tutorialShown = await _tutorialService.isTutorialShown();
      if (!tutorialShown && mounted) {
        _showTutorial();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page over the screen, as the exit: the tour, which sits above the
    // whole app, goes, unseen.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) _dismissTutorial();
  }

  @override
  void dispose() {
    _tour?.dismiss();
    _tabController.dispose();
    super.dispose();
  }

  /// Shows the guided tour: on the first visit, and again from the help
  /// button. The tour does what it shows, as the taps would: it types a
  /// value, adds it to the sale, opens the items, and creates a sample
  /// product. Its end, by its last step or by "Skip", marks it seen and
  /// takes them away.
  void _showTutorial() {
    if (_touring) return;
    _typedBeforeTour = valorDigitado;
    _tabBeforeTour = _tabController.index;
    setState(() => _touring = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_touring || _tour != null) return;
      _tour = GuidedTour.show(
        context,
        steps: _tutorialSteps(AppLocalizations.of(context)),
        onEnd: (_) {
          _tour = null;
          unawaited(_tutorialService.setTutorialShown());
          if (!mounted) return;
          setState(() => _touring = false);
          unawaited(_undoTutorial());
        },
      );
    });
  }

  /// Closes the tour unseen, and takes away what it put on the screen,
  /// after the build that found it out.
  void _dismissTutorial() {
    if (!_touring) return;
    _tour?.dismiss();
    _tour = null;
    _touring = false;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_undoTutorial());
    });
  }

  /// From the welcome to the end: the keypad, "+", the items, the product
  /// button, a product, the charge, and the clear pill.
  List<GuidedTourStep> _tutorialSteps(AppLocalizations t) => [
    GuidedTourStep(
      title: t.merchant_welcome_title,
      body: t.merchant_welcome_body,
    ),
    GuidedTourStep(
      target: _valorInputKey,
      title: t.merchant_step_enter_value_title,
      body: t.merchant_step_enter_value_body,
      radius: 10,
      enter: () async {
        await _showTab(0);
        if (mounted) setState(() => valorDigitado = '20.00');
      },
    ),
    GuidedTourStep(
      target: _addButtonKey,
      title: t.merchant_step_add_value_title,
      body: t.merchant_step_add_value_body,
      // The corners of the key, with the 5 points of light around it.
      radius: KeypadWidget.keyRadius + 5,
    ),
    GuidedTourStep(
      target: _itemsTabKey,
      title: t.merchant_step_items_tab_title,
      body: t.merchant_step_items_tab_body,
      radius: 24,
      // As a tap on "+": the value goes to the sale.
      enter: () async => _tourLineId = _adicionarAoTotal(),
    ),
    GuidedTourStep(
      target: _addProductButtonKey,
      title: t.merchant_step_create_product_title,
      body: t.merchant_step_create_product_body,
      // The add button is a capsule.
      radius: 28,
      enter: () => _showTab(1),
    ),
    GuidedTourStep(
      target: _firstProductKey,
      title: t.merchant_step_edit_delete_title,
      body: t.merchant_step_edit_delete_body,
      radius: 10,
      enter: _createTutorialProduct,
    ),
    GuidedTourStep(
      target: _finalizarVendaKey,
      title: t.merchant_step_finalize_title,
      body: t.merchant_step_finalize_body,
      radius: 10,
    ),
    GuidedTourStep(
      target: _limparKey,
      title: t.merchant_step_clear_cart_title,
      body: t.merchant_step_clear_cart_body,
      radius: 24,
    ),
    GuidedTourStep(
      title: t.merchant_tutorial_done_title,
      body: t.merchant_tutorial_done_body,
    ),
  ];

  /// Opens the tab [index] and waits until it stands still.
  Future<void> _showTab(int index) async {
    if (!mounted) return;
    if (_tabController.index != index) _tabController.animateTo(index);
    for (var frame = 0; frame < 120; frame++) {
      if (!mounted || !_tabController.indexIsChanging) return;
      await SchedulerBinding.instance.endOfFrame;
    }
  }

  /// Creates the sample product, as the add button would, and waits until
  /// its row shows. The tour takes it away at its end.
  Future<void> _createTutorialProduct() async {
    if (!mounted) return;
    final name = AppLocalizations.of(context).merchant_default_product_name;
    final before = {
      for (final product in await ref.read(productControllerProvider.future))
        product.id,
    };
    await _adicionarItem(
      ProductEntity(name: name, price: 21.00, createdAt: DateTime.now()),
    );
    if (!mounted) return;
    final after = await ref.read(productControllerProvider.future);
    _tourProductId = [
      for (final product in after)
        if (!before.contains(product.id)) product.id,
    ].firstOrNull;
    await GuidedTour.untilShown(_firstProductKey);
  }

  /// Takes away what the tour put on the screen, and nothing else: the
  /// line it added to the sale, the sample product, the value it typed and
  /// the tab it opened.
  Future<void> _undoTutorial() async {
    final line = _tourLineId;
    final product = _tourProductId;
    _tourLineId = null;
    _tourProductId = null;
    if (line != null) {
      ref
          .read(cartControllerProvider.notifier)
          .updateQuantity(line, '', 0, false);
    }
    _tabController.animateTo(_tabBeforeTour);
    setState(() => valorDigitado = _typedBeforeTour);
    if (product == null) return;
    try {
      await ref.read(productControllerProvider.notifier).removeProduct(product);
    } catch (e, st) {
      // Only the sample product of the tutorial: the user can remove it.
      AppLoggerService().caught(
        'MerchantMode',
        'tutorial sample product not removed',
        e,
        stackTrace: st,
      );
    }
  }

  void _adicionarNumero(String numero) {
    final String valorLimpo =
        valorDigitado.replaceAll('.', '').replaceAll(',', '') + numero;
    final double valor = double.parse(valorLimpo) / 100;
    if (valor > _kMaxKeypadValue) return;
    setState(() {
      valorDigitado = valor.toStringAsFixed(2);
    });
  }

  void _apagarNumero() {
    setState(() {
      if (valorDigitado.length > 1) {
        String valorLimpo = valorDigitado
            .replaceAll('.', '')
            .replaceAll(',', '');
        if (valorLimpo.length > 1) {
          valorLimpo = valorLimpo.substring(0, valorLimpo.length - 1);
          double valor = double.parse(valorLimpo) / 100;
          valorDigitado = valor.toStringAsFixed(2);
        } else {
          valorDigitado = '0.00';
        }
      } else {
        valorDigitado = '0.00';
      }
    });
  }

  void _limparValor() {
    ref.read(cartControllerProvider.notifier).clearCart();
  }

  /// Adds the typed value to the sale as a line of its own, and returns
  /// the id of the line, or null when nothing was typed.
  int? _adicionarAoTotal() {
    int? line;
    setState(() {
      final typedCents = merchantTypedCents(valorDigitado);
      if (typedCents > 0) {
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final looseLabel = AppLocalizations.of(context).merchant_loose_value;
        ref
            .read(cartControllerProvider.notifier)
            .updateQuantity(timestamp, looseLabel, typedCents / 100, true);
        line = timestamp;
      }
      valorDigitado = '0.00';
    });
    return line;
  }

  /// Adds a product to the database
  Future<void> _adicionarItem(ProductEntity product) async {
    try {
      await ref.read(productControllerProvider.notifier).addProduct(product);
    } catch (e) {
      if (mounted) {
        AppSnackBar.error(
          context,
          AppLocalizations.of(
            context,
          ).merchant_add_product_error(humanizeError(context, e)),
        );
      }
    }
  }

  /// Opens edit modal for a product at the given index
  Future<void> _editarItem(int index) async {
    final productsAsync = ref.read(productControllerProvider);
    final products = productsAsync.maybeWhen(
      data: (data) => data,
      orElse: () => <ProductEntity>[],
    );

    if (index >= products.length) return;

    final product = products[index];

    AddEditItemModal.mostrarBottomSheetEditar(context, product, (
      ProductEntity updatedProduct,
    ) async {
      try {
        await ref
            .read(productControllerProvider.notifier)
            .updateProduct(updatedProduct);
      } catch (e) {
        if (mounted) {
          AppSnackBar.error(
            context,
            AppLocalizations.of(
              context,
            ).merchant_update_product_error(humanizeError(context, e)),
          );
        }
      }
    });
  }

  Future<void> _removerItem(int index) async {
    try {
      final productsAsync = ref.read(productControllerProvider);
      final products = productsAsync.maybeWhen(
        data: (data) => data,
        orElse: () => <ProductEntity>[],
      );

      if (index >= products.length) return;

      final product = products[index];
      if (product.id != null) {
        await ref
            .read(productControllerProvider.notifier)
            .removeProduct(product.id!);
      }
    } catch (e) {
      if (mounted) {
        AppSnackBar.error(
          context,
          AppLocalizations.of(
            context,
          ).merchant_remove_product_error(humanizeError(context, e)),
        );
      }
    }
  }

  void _atualizarQuantidade(int index, bool incrementar) {
    final productsAsync = ref.read(productControllerProvider);
    final products = productsAsync.maybeWhen(
      data: (data) => data,
      orElse: () => <ProductEntity>[],
    );

    if (index >= products.length) return;

    final product = products[index];
    if (product.id != null) {
      ref
          .read(cartControllerProvider.notifier)
          .updateQuantity(
            product.id!,
            product.name,
            product.price,
            incrementar,
          );
    }
  }

  /// Shows the add product modal
  void _mostrarBottomSheetAdicionar({String? nome, String? preco}) {
    AddEditItemModal.mostrarBottomSheetAdicionar(
      context,
      _adicionarItem,
      nomePadrao: nome,
      precoPadrao: preco,
      adicionarButtonKey: _adicionarModalButtonKey,
    );
  }

  /// Opens the charge of the sale. Both ways to charge are Pix, so a
  /// device where Pix is closed learns why here, before the charge screen
  /// asks the API for anything.
  Future<void> _finalizarVenda() async {
    if (!await ensurePixAccess(context, ref) || !mounted) return;
    final t = AppLocalizations.of(context);
    final typedCents = merchantTypedCents(valorDigitado);
    final items = [...ref.read(cartControllerProvider.notifier).cartItems];
    if (typedCents > 0) {
      items.add(
        CartItemEntity(
          productId: DateTime.now().millisecondsSinceEpoch,
          name: t.merchant_loose_value,
          price: typedCents / 100,
          quantity: 1,
        ),
      );
    }
    // The sale is charged in cents, the sum of the lines the charge lists.
    final amountInCents = merchantSaleCents(items);

    if (amountInCents <= 0) {
      AppSnackBar.warning(context, t.merchant_add_item_first);
      return;
    }

    if (amountInCents < FinalizarVendaButton.minSaleCents) {
      AppSnackBar.error(context, t.merchant_min_sale_value);
      return;
    }

    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (context) => MerchantChargeScreen(
              amountInCents: amountInCents,
              items: items,
            ),
          ),
        )
        .then((_) {
          if (!mounted) return;
          setState(() {
            valorDigitado = '0.00';
          });
          ref.read(cartControllerProvider.notifier).clearCart();
        });
  }

  Future<void> _handleWillPop() async {
    // Navigate to exit screen instead of PIN verification
    context.push('/merchant/exit');
  }

  /// Asks before the cart is cleared. The cart holds the whole sale, so a
  /// stray tap must not lose it.
  Future<void> _confirmClearCart() async {
    final t = AppLocalizations.of(context);
    final confirmed = await showMerchantConfirmDialog(
      context,
      title: t.merchant_clear_cart_confirm_title,
      message: t.merchant_clear_cart_confirm_body,
      confirmLabel: t.merchant_clear_cart,
    );
    if (confirmed && mounted) _limparValor();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (!didPop) {
          await _handleWillPop();
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            const Positioned.fill(child: AppBackdrop()),
            SafeArea(
              bottom: false,
              // A tablet keeps the till at the width of a form, centred: the
              // keypad does not stretch across the screen.
              child: AdaptiveWidth(
                maxWidth:
                    AdaptiveLayout.formWidth + AdaptiveLayout.phoneGutter * 2,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Consumer(
                        builder: (context, ref, child) {
                          final valorReais = ref.watch(cartTotalProvider);
                          return Container(
                            key: _headerKey,
                            child: MerchantHeaderWidget(
                              totalAmountInBRL: valorReais,
                              onClearCart: _confirmClearCart,
                              onBack: _handleWillPop,
                              clearButtonKey: _limparKey,
                              totalAmountKey: _valorTotalKey,
                              onHelp: _touring ? null : _showTutorial,
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: MerchantSegmentedTabs(
                        controller: _tabController,
                        segments: [
                          MerchantSegment(
                            icon: Icons.dialpad_rounded,
                            label: t.merchant_tab_keypad,
                          ),
                          MerchantSegment(
                            key: _itemsTabKey,
                            icon: Icons.inventory_2_outlined,
                            label: t.merchant_tab_items,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          KeypadWidget(
                            typedValue: valorDigitado,
                            onAddDigit: _adicionarNumero,
                            onDeleteDigit: _apagarNumero,
                            onAddToTotal: _adicionarAoTotal,
                            valueInputKey: _valorInputKey,
                            addButtonKey: _addButtonKey,
                          ),
                          Consumer(
                            builder: (context, ref, child) {
                              final productsAsync = ref.watch(
                                productControllerProvider,
                              );

                              return productsAsync.when(
                                data: (products) {
                                  return Consumer(
                                    builder: (context, ref, child) {
                                      final cart = ref.watch(
                                        cartControllerProvider,
                                      );

                                      return ItemsListWidget(
                                        products: products,
                                        cart: cart,
                                        onEditItem: _editarItem,
                                        onRemoveItem: _removerItem,
                                        onUpdateQuantity: _atualizarQuantidade,
                                        onAddItem: _mostrarBottomSheetAdicionar,
                                        addButtonKey: _addProductButtonKey,
                                        firstItemKey: _firstProductKey,
                                      );
                                    },
                                  );
                                },
                                loading: () => const ItemsListSkeleton(),
                                error: (error, stackTrace) => ItemsListError(
                                  details: humanizeError(context, error),
                                  onRetry: () {
                                    ref.invalidate(productControllerProvider);
                                  },
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    Consumer(
                      builder: (context, ref, child) {
                        final cart = ref.watch(cartControllerProvider);
                        final saleCents =
                            merchantSaleCents(cart.values) +
                            merchantTypedCents(valorDigitado);
                        return FinalizarVendaButton(
                          onPressed: _finalizarVenda,
                          totalOrderAmount: saleCents / 100,
                          buttonKey: _finalizarVendaKey,
                          // The limit per transaction, as every Pix that the
                          // user receives.
                          maxSaleAmount: ref
                              .watch(levelsProvider)
                              .valueOrNull
                              ?.allowedSpending,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
