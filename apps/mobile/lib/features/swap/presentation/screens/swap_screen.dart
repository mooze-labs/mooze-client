import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:shimmer/shimmer.dart';
import 'package:fpdart/fpdart.dart' show Either, Left, Right;
import 'package:mooze_mobile/shared/prices/models.dart' show Currency;

import '../providers/swap_controller.dart';
import '../providers/swap_execution_provider.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';
import '../widgets/confirm_swap_bottom_sheet.dart';
import '../widgets/btc_lbtc_swap_warning_sheet.dart';
import '../widgets/no_liquidity_dialog.dart';
import '../helpers/peg_error_text.dart';
import '../helpers/peg_swap_helper.dart';
import '../helpers/sideshift_swap_error_text.dart';
import '../helpers/sideshift_swap_helper.dart';
import '../providers/sideshift_swap_execution_provider.dart';
import '../providers/sideshift_swap_quote_controller.dart';
import '../utils/sideshift_swap_format.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_powered_by.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import '../../di/providers/peg_providers.dart';
import '../../domain/entities/peg.dart';
import '../../domain/entities/peg_error.dart';
import '../../domain/usecases/peg_amount_validation.dart';
import '../../domain/usecases/peg_orchestrator.dart';
import '../providers/peg_quote_controller.dart';
import '../providers/swap_onboarding_provider.dart';
import '../widgets/swap_tour.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import '../utils/swap_amount_units.dart';
import '../utils/swap_rate_format.dart';
import 'package:mooze_mobile/shared/entities/asset.dart' as core;
import 'package:mooze_mobile/shared/formatters/below_cent.dart';
import 'package:mooze_mobile/shared/formatters/decimal_amount_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/formatters/pasted_amount.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fiat_price_provider.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/widgets/buttons/text_button.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_indicator.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_price_info_overlay.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' hide balanceProvider;
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/routes.dart'
    show PageVisibilityProvider;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// PageView index of the swap screen in [_MainNavigationScaffold].
/// Kept in sync with the `children:` order in `wallet/routes.dart`.
const int _swapPageIndex = 3;

class SwapScreen extends ConsumerStatefulWidget {
  const SwapScreen({super.key});

  @override
  ConsumerState<SwapScreen> createState() => _SwapScreenState();
}

class _SwapScreenState extends ConsumerState<SwapScreen> {
  final TextEditingController _fromAmountController = TextEditingController();
  late final TextEditingController _fromAmountDecimalController;
  core.Asset _fromAsset = core.Asset.depix;
  core.Asset _toAsset = core.Asset.lbtc;
  Timer? _debounce;
  bool _isSyncingDecimal = false;
  bool _hasShownNoLiquidityDialog = false;
  bool _useDrain = false;

  /// The rules of mooze-core for a peg amount, with the request they
  /// checked. A check of another amount does not count.
  ({PegQuoteRequest request, PegAmountValidation validation})? _pegCheck;

  /// Set from a tap on Swap for a peg until its sheet closes. The checks
  /// before the sheet take a moment, and a second tap in it must not start
  /// a second peg.
  bool _pegSwapInFlight = false;

  /// The same for a swap through SideShift.
  bool _sideshiftSwapInFlight = false;

  /// Set from a tap on Max of a SideShift swap until its amount is known:
  /// the receive amount loads at once, and a second tap asks nothing more.
  bool _sideshiftMaxInFlight = false;
  bool _hasCheckedBtcLbtcWarning = false;
  bool _isFiatMode = false;
  double? _cachedFromPrice;

  /// Cached locale used by listeners that have no [BuildContext]
  /// (e.g. [_syncDecimalFromAmount]). Refreshed in
  /// [didChangeDependencies] whenever Flutter's locale changes.
  String _locale = 'en_US';

  /// How the app language writes a stablecoin amount: `10,5` in pt and es.
  MoneyLocale get _moneyLocale => MoneyLocale.of(_locale);

  bool _lifecycleArmed = true;

  ValueNotifier<double>? _pageFloatNotifier;

  /// The guided tour of the screen, and the one on screen, if any.
  final _tour = SwapTour();
  GuidedTour? _tourShown;

  /// Set from the moment the tour is asked for until it ends. The light
  /// does not follow a widget that moves, so the statuses that come and go
  /// (the offline pill, the banners, the rate line) stay hidden meanwhile.
  bool _touring = false;

  /// Conservative fallback floor, used only when SideSwap's `server_status`
  /// is unreachable. The real minimums are per-direction and come from
  /// [pegLimitsProvider] (10 000 peg-in / 25 000 peg-out).
  static const int _minBtcLbtcSwapSats = 25000;

  bool get _isBtcLbtcSwap {
    return (_fromAsset == core.Asset.btc && _toAsset == core.Asset.lbtc) ||
        (_fromAsset == core.Asset.lbtc && _toAsset == core.Asset.btc);
  }

  /// The pair on screen when it runs through SideShift: BTC against USDt
  /// or DePix, both ways.
  SideshiftSwapPair? get _sideshiftPair =>
      SideshiftSwapPair.of(_fromAsset, _toAsset);

  bool get _isSideshiftSwap => _sideshiftPair != null;

  @override
  void initState() {
    super.initState();
    _fromAmountDecimalController = TextEditingController();

    _validateAndAdjustAssets();

    _fromAmountController.addListener(_syncDecimalFromAmount);

    Future.microtask(
      () => ref.read(swapControllerProvider.notifier).loadMetadata(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _locale = Localizations.localeOf(context).toString();

    final newNotifier = PageVisibilityProvider.pageFloatOf(context);
    if (!identical(_pageFloatNotifier, newNotifier)) {
      _pageFloatNotifier?.removeListener(_onPageFloatChanged);
      _pageFloatNotifier = newNotifier;
      _pageFloatNotifier?.addListener(_onPageFloatChanged);
      _onPageFloatChanged();
    }

    // A page pushed over the tabs (a payment link, say) hides the screen,
    // not the tour, which sits above the whole app: it goes.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) _dismissTour();
  }

  bool _isSettled(double page) => (page - _swapPageIndex).abs() < 0.001;

  /// Shows the guided tour on the first visit, after the frame that laid
  /// out its widgets. Only in the main pager: the tour waits for the tab to
  /// stand still, and a screen without the pager never knows that.
  void _startTourOnFirstVisit() {
    if (_touring) return;
    if (ref.read(guidedTourSeenProvider(SwapTour.id))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _touring) return;
      final page = _pageFloatNotifier?.value;
      if (page == null || !_isSettled(page)) return;
      if (ref.read(guidedTourSeenProvider(SwapTour.id))) return;
      // A sheet or a dialog on top: not now, the next visit.
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
      _showTour();
    });
    // The tab may come to rest with nothing left to draw, as after a jump
    // of the pager: without a frame, the callback above would wait.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Shows the guided tour; the help button shows it again at any time.
  /// The statuses that come and go leave first, and the light comes in the
  /// next frame, with every widget in its place. Ending the tour, by its
  /// last step or by "Skip", marks it seen and brings them back.
  void _showTour() {
    _tourShown?.dismiss();
    _tourShown = null;
    setState(() => _touring = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_touring || _tourShown != null) return;
      _tourShown = GuidedTour.show(
        context,
        steps: _tour.steps(
          AppLocalizations.of(context),
          currency: ref.read(currencyControllerProvider).name,
        ),
        onEnd: (_) {
          _tourShown = null;
          if (!mounted) return;
          setState(() => _touring = false);
          unawaited(
            ref.read(guidedTourSeenProvider(SwapTour.id).notifier).markSeen(),
          );
        },
      );
    });
  }

  /// Closes the tour unseen: the user did not end it. Its callers rebuild
  /// the screen right after (the tab leaves, a page comes on top), and the
  /// statuses come back with that build.
  void _dismissTour() {
    _tourShown?.dismiss();
    _tourShown = null;
    _touring = false;
  }

  void _onPageFloatChanged() {
    if (!mounted) return;
    final notifier = _pageFloatNotifier;
    if (notifier == null) return;
    final overlap = (notifier.value - _swapPageIndex).abs() < 1.0;
    // The tour points at the widgets of the tab: it starts once the tab
    // stands still, and goes away with the tab.
    if (!overlap) _dismissTour();
    if (_isSettled(notifier.value)) _startTourOnFirstVisit();
    if (overlap == _lifecycleArmed) return;

    final wasDisarmed = !_lifecycleArmed;
    setState(() => _lifecycleArmed = overlap);

    if (overlap && wasDisarmed) {
      debugPrint(
        '[SwapScreen] viewport entered (page=${notifier.value}) — '
        'refreshing metadata on fresh chain',
      );
      Future.microtask(() {
        if (!mounted) return;
        ref.read(swapControllerProvider.notifier).loadMetadata();
      });
    } else if (!overlap) {
      debugPrint(
        '[SwapScreen] viewport exited (page=${notifier.value}) — '
        'disarming WS',
      );
    }
  }

  void _syncDecimalFromAmount() {
    if (_isSyncingDecimal) return;
    if (_isFiatMode) return;
    _isSyncingDecimal = true;

    final text = _fromAmountController.text.trim();
    if (text.isEmpty) {
      if (_fromAmountDecimalController.text.isNotEmpty) {
        _fromAmountDecimalController.text = '';
      }
    } else {
      final amount = BigInt.tryParse(text);
      if (amount != null && amount > BigInt.zero) {
        final isBtcOrLbtc =
            _fromAsset == core.Asset.btc || _fromAsset == core.Asset.lbtc;

        String newValue;
        if (isBtcOrLbtc) {
          // Format with locale-aware thousands separators so the
          // displayed text matches what the input formatter would
          // produce on user keystrokes.
          newValue = NumberFormat('#,##0', _locale).format(amount.toInt());
        } else {
          // Cut down, so Max never shows more than the balance; the
          // exact base units stay in `_fromAmountController`.
          newValue = SwapAmountUnits.formatField(
            amount,
            _fromAsset,
            _moneyLocale,
          );
        }

        if (_fromAmountDecimalController.text != newValue) {
          _fromAmountDecimalController.text = newValue;
        }
      }
    }

    _isSyncingDecimal = false;
  }

  /// Every pair of two different assets swaps: BTC against L-BTC through
  /// the peg, against USDt or DePix through SideShift, and the Liquid
  /// assets among themselves on the market.
  void _validateAndAdjustAssets() {
    if (_fromAsset == _toAsset) {
      _toAsset = core.Asset.values.firstWhere((a) => a != _fromAsset);
    }
  }

  @override
  void deactivate() {
    debugPrint('[SwapScreen] Deactivating - disposing swap provider');
    ref.invalidate(swapControllerProvider);
    super.deactivate();
  }

  @override
  void dispose() {
    _dismissTour();
    _debounce?.cancel();
    _pageFloatNotifier?.removeListener(_onPageFloatChanged);
    _pageFloatNotifier = null;
    _fromAmountController.removeListener(_syncDecimalFromAmount);
    _fromAmountController.dispose();
    _fromAmountDecimalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    if (!_lifecycleArmed) {
      return const SizedBox.shrink();
    }

    // A phone keeps its margin; a tablet centres the form at its width.
    final gutter = AdaptiveLayout.gutterFor(
      MediaQuery.sizeOf(context).width,
      maxWidth: AdaptiveLayout.formWidth,
    );

    final swapState = ref.watch(swapControllerProvider);
    final pegQuote = ref.watch(pegQuoteControllerProvider);
    final sideshiftQuote = ref.watch(sideshiftSwapQuoteControllerProvider);

    final isLoading = swapState.loading;
    // The market's errors say nothing about a swap through SideShift.
    final error = _isSideshiftSwap ? null : swapState.error;
    // A swap (or a peg) of this wallet whose outcome is unknown could be
    // done a second time, and a swap still running may still complete: no
    // new one of the same kind until they settle. A send of unknown outcome
    // leaves it on: the core never spends that send's coins here. The core
    // journals a SideShift deposit as a cross-chain spend.
    final spendWallet =
        _fromAsset == core.Asset.btc ? ChainId.bitcoin : ChainId.liquid;
    final spendKind =
        _isSideshiftSwap
            ? SpendKind.crossChain
            : !_isBtcLbtcSwap
            ? SpendKind.swap
            : spendWallet == ChainId.bitcoin
            ? SpendKind.pegIn
            : SpendKind.pegOut;
    final blocked =
        ref.watch(blockingOperationProvider((spendWallet, spendKind))) !=
            null ||
        (ref.watch(swapExecutionProvider)?.running ?? false) ||
        ref.watch(sideshiftSwapExecutionProvider);

    if (error != null &&
        error.code == SwapErrorCode.noLiquidity &&
        !_hasShownNoLiquidityDialog) {
      _hasShownNoLiquidityDialog = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          NoLiquidityDialog.show(context, onRetry: _requestQuoteDebounced);
          ref.read(swapControllerProvider.notifier).resetQuote();
        }
      });
    }

    if (error == null || error.code != SwapErrorCode.noLiquidity) {
      _hasShownNoLiquidityDialog = false;
    }

    final exchangeRate = swapState.exchangeRate;

    final currency = ref.watch(currencyControllerProvider.notifier);
    final canToggleFiatMode = _cachedFromPrice != null && _cachedFromPrice! > 0;
    // On the smallest phones, the title fits beside the offline pill only
    // with the last actions closer together.
    final actionDensity =
        MediaQuery.sizeOf(context).width < 360
            ? const VisualDensity(horizontal: -2)
            : null;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        extendBody: true,
        // The app bar and the body share the backdrop of the main screens.
        extendBodyBehindAppBar: true,
        appBar: BackdropAppBar(
          title: Text(t.swap_title),
          actions: [
            KeyedSubtree(
              key: _tour.fiat,
              child: _FiatModeSwitch(
                isFiatMode: _isFiatMode,
                currencyIcon: currency.icon,
                enabled: canToggleFiatMode,
                onChanged: (value) {
                  if (!canToggleFiatMode) return;
                  if (value == _isFiatMode) return;
                  _toggleFiatMode();
                },
              ),
            ),
            if (!_touring)
              OfflineIndicator(
                onTap: () => OfflinePriceInfoOverlay.show(context),
              ),
            ServiceCompanyInfoButton(
              operation: _isSideshiftSwap
                  ? ServiceOperation.sideshiftSwap
                  : _isBtcLbtcSwap
                  ? ServiceOperation.peg
                  : ServiceOperation.liquidSwap,
              visualDensity: actionDensity,
            ),
            IconButton(
              tooltip: t.guided_tour_show_again,
              visualDensity: actionDensity,
              onPressed: _showTour,
              // Neutral: the brand color stays on the main action.
              icon: Icon(
                Icons.help_outline_rounded,
                size: 22,
                color: context.colors.textPrimary,
              ),
            ),
            // On a tablet the actions end where the form ends.
            if (gutter > AdaptiveLayout.phoneGutter)
              SizedBox(width: gutter - AdaptiveLayout.phoneGutter),
          ],
        ),
        body: Stack(
          children: [
            const Positioned.fill(child: AppBackdrop()),
            SafeArea(
              bottom: false,
              child: Padding(
          // No outer card surface — the From/To cards already carry
          // their own elevated surfaces. A third wrapper just stacked
          // surfaces and muddied the contrast in both themes.
          // On a tablet the form keeps the width of a form, centred.
          padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 16),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                KeyedSubtree(key: _tour.send, child: _from(context)),
                _SwapDirectionChip(
                  circleKey: _tour.reverse,
                  onTap: () async {
                    final oldFromAsset = _fromAsset;
                    final oldToAsset = _toAsset;

                    _fromAmountController.text = '';
                    _fromAmountDecimalController.text = '';

                    await ref
                        .read(swapControllerProvider.notifier)
                        .resetQuote();

                    if (!mounted) return;

                    ref
                        .read(sideshiftSwapQuoteControllerProvider.notifier)
                        .clear();
                    setState(() {
                      final tmp = _fromAsset;
                      _fromAsset = _toAsset;
                      _toAsset = tmp;
                      _useDrain = false;
                    });

                    ref.invalidate(fiatPriceProvider(oldFromAsset));
                    ref.invalidate(fiatPriceProvider(oldToAsset));
                    ref.invalidate(fiatPriceProvider(_fromAsset));
                    ref.invalidate(fiatPriceProvider(_toAsset));

                    ref.invalidate(balanceProvider(oldFromAsset));
                    ref.invalidate(balanceProvider(oldToAsset));
                    ref.invalidate(balanceProvider(_fromAsset));
                    ref.invalidate(balanceProvider(_toAsset));
                    unawaited(_prepareSideshiftPair());

                    if (mounted) setState(() {});
                  },
                ),
                KeyedSubtree(key: _tour.receive, child: _to(context)),
                const SizedBox(height: 15),
                if (isLoading || _touring)
                  SizedBox.shrink()
                else if (_isBtcLbtcSwap && _pegQuoteFor(pegQuote) != null)
                  // The fees of the live peg quote, where the other pairs
                  // show their rate.
                  Center(
                    child: Text(
                      '${t.swap_confirm_total_fees} '
                      '${_formatSats(_pegQuoteFor(pegQuote)!.totalFeeSat)} sats',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: context.colors.textSecondary,
                      ),
                    ),
                  )
                else if (_sideshiftQuoteFor(sideshiftQuote) case final quote?)
                  // The deposit's network fee: what SideShift takes is
                  // already out of the amount received.
                  Center(
                    child: Text(
                      t.swap_sideshift_network_fee_line(
                        SideshiftSwapFormat.fee(quote, _locale),
                      ),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: context.colors.textSecondary,
                      ),
                    ),
                  )
                else if (!_isBtcLbtcSwap &&
                    !_isSideshiftSwap &&
                    _fromAmountController.text.isNotEmpty &&
                    swapState.currentQuote?.quote != null) ...[
                  _RateIndicator(
                    remainingMs:
                        swapState.millisecondsRemaining ??
                        swapState.ttlMilliseconds,
                    totalMs: swapState.ttlMilliseconds,
                    showShimmer:
                        swapState.status == QuoteStatus.fetching ||
                        swapState.status == QuoteStatus.refreshing,
                    rateText: _rateLineText(exchangeRate),
                    onTap:
                        ref
                            .read(swapControllerProvider.notifier)
                            .requestFreshQuote,
                  ),
                ],
                if (error != null && !_touring) const SizedBox(height: 8),
                if (error != null &&
                    !_touring &&
                    error.code != SwapErrorCode.noLiquidity &&
                    // The pending banner says it, with its check.
                    error.code != SwapErrorCode.outcomeUnknown)
                  FutureBuilder<bool>(
                    future: _hasInsufficientBalance(),
                    builder: (context, snapshot) {
                      final hasInsufficientBalance = snapshot.data ?? false;
                      final isInsufficientError =
                          error.code == SwapErrorCode.insufficientBalance ||
                          hasInsufficientBalance;
                      final isUtxoError = error.code == SwapErrorCode.utxoBusy;

                      final _StatusTone tone;
                      final IconData icon;
                      final String message;
                      if (isUtxoError) {
                        tone = _StatusTone.info;
                        icon = Icons.schedule;
                        message = error.localize(context);
                      } else if (isInsufficientError &&
                          _fromAmountController.text.isNotEmpty) {
                        tone = _StatusTone.warning;
                        icon = Icons.warning_amber_rounded;
                        message = t.swap_insufficient_balance;
                      } else {
                        tone = _StatusTone.error;
                        icon = Icons.error_outline;
                        message = error.localize(context);
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _StatusBanner(
                          tone: tone,
                          icon: icon,
                          message: message,
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 16),
                if (_isSideshiftSwap)
                  const CrossChainPoweredBy()
                else
                  Center(
                    child: Text(
                      'Powered by sideswap.io',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: context.colors.textTertiary,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),

                Builder(
                  builder: (context) {
                    final hasQuote = swapState.currentQuote?.quote != null;

                    final isQuoteValid =
                        !hasQuote ||
                        (swapState.lastSendAssetId == _fromAsset.id &&
                            swapState.lastReceiveAssetId == _toAsset.id);

                    // No peg on a test network: said at once, with no
                    // amount and no request to SideSwap.
                    final pegsClosed =
                        _isBtcLbtcSwap && !ref.watch(pegsAvailableProvider);
                    // A peg goes on only with a live quote of the amount on
                    // screen, Max included: the rules of mooze-core passed
                    // and mooze-core priced it. Below the minimum, SideSwap
                    // pays nothing out and the funds are lost.
                    final pegRequest =
                        _isBtcLbtcSwap && !pegsClosed
                            ? _pegQuoteRequest()
                            : null;
                    final pegIssue =
                        pegsClosed
                            ? t.swap_peg_unavailable_test_network
                            : pegRequest == null
                            ? null
                            : _pegIssue(t, pegQuote, pegRequest);
                    // The same for SideShift, mainnet only: on a test
                    // network nothing is asked.
                    final sideshiftClosed =
                        _isSideshiftSwap &&
                        !ref.watch(sideshiftSwapsAvailableProvider);
                    final sideshiftRequest =
                        _isSideshiftSwap && !sideshiftClosed
                            ? _sideshiftQuoteRequest()
                            : null;
                    final sideshiftIssue =
                        sideshiftClosed
                            ? t.swap_sideshift_unavailable_test_network
                            : sideshiftRequest == null
                            ? null
                            : _sideshiftIssue(
                              t,
                              sideshiftQuote,
                              sideshiftRequest,
                            );
                    final issue = pegIssue ?? sideshiftIssue;
                    // A swap through SideShift goes on only with a ready
                    // quote of the amount on screen, limits and balance
                    // checked.
                    final canProceed =
                        _isSideshiftSwap
                            ? sideshiftRequest != null &&
                                sideshiftQuote.isReadyFor(sideshiftRequest)
                            : _isBtcLbtcSwap
                            ? pegRequest != null &&
                                (_pegValidationFor(pegRequest)?.isValid ??
                                    false) &&
                                pegQuote.isReadyFor(pegRequest) &&
                                !isLoading
                            : _fromAmountController.text.isNotEmpty &&
                                hasQuote &&
                                isQuoteValid &&
                                !isLoading;
                    final canSwap = canProceed && !blocked;

                    return Column(
                      children: [
                        if (!_touring)
                          PendingOperationBanner(
                            wallet: spendWallet,
                            kind: spendKind,
                          ),
                        if (issue != null && !_touring)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _StatusBanner(
                              tone: _StatusTone.warning,
                              icon: Icons.info_outline,
                              message: issue,
                            ),
                          ),
                        KeyedSubtree(
                          key: _tour.review,
                          child: PrimaryButton(
                          text: t.swap_title,
                          isEnabled: canSwap,
                          onPressed:
                              canSwap
                                  ? () async {
                                    if (_isBtcLbtcSwap) {
                                      _handleBtcLbtcSwap();
                                      return;
                                    }
                                    if (_isSideshiftSwap) {
                                      _handleSideshiftSwap();
                                      return;
                                    }

                                    // First click: the debounced quote
                                    // from typing is already on screen,
                                    // so open the sheet immediately —
                                    // no extra round-trip. `show` returns
                                    // false if a sheet is already visible
                                    // (rapid double-tap guard).
                                    final didOpen =
                                        await ConfirmSwapBottomSheet.show(
                                          context,
                                          onSuccess: _clearSwapFields,
                                          onError: _clearSwapFields,
                                        );

                                    if (!mounted) return;
                                    if (!didOpen) return;

                                    // After the sheet closes, refresh
                                    // the quote subscription so the next
                                    // open starts with a fresh quote_id
                                    // and a full TTL. Skip if the swap
                                    // succeeded or errored (both clear
                                    // the input via _clearSwapFields).
                                    final remaining = BigInt.tryParse(
                                      _fromAmountController.text.trim(),
                                    );
                                    if (remaining == null ||
                                        remaining <= BigInt.zero) {
                                      return;
                                    }
                                    final controller = ref.read(
                                      swapControllerProvider.notifier,
                                    );
                                    await controller.resetQuote();
                                    if (!mounted) return;
                                    await controller.startQuote(
                                      sendAsset: _fromAsset.id,
                                      receiveAsset: _toAsset.id,
                                      amount: remaining,
                                    );
                                  }
                                  : null,
                        ),
                        ),
                        SizedBox(height: 120),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
            ),
          ],
        ),
      ),
    );
  }

  // FROM card
  Widget _from(BuildContext context) {
    final t = AppLocalizations.of(context);
    final currencyEnum = ref.watch(currencyControllerProvider);

    // Any asset swaps for any other: BTC goes to L-BTC through the peg and
    // to USDt or DePix through SideShift.
    final fromOptions =
        core.Asset.values.where((asset) => asset != _toAsset).toList();

    if (!fromOptions.contains(_fromAsset)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setState(() {
          _fromAsset = fromOptions.first;
        });
      });
    }
    final theme = Theme.of(context);

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: _swapCardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header: label + fiat-estimate / MAX ────────────────────
          Row(
            children: [
              _CardLabel(t.swap_you_send),
              const Spacer(),
              FutureBuilder<Either<String, double>>(
                future: ref.watch(fiatPriceProvider(_fromAsset).future),
                builder: (context, snapshot) {
                  final secondaryStyle = theme.textTheme.labelMedium?.copyWith(
                    color: context.colors.textSecondary,
                  );
                  if (!snapshot.hasData) {
                    return Text('—', style: secondaryStyle);
                  }
                  return snapshot.data!.fold(
                    (_) => Text('—', style: secondaryStyle),
                    (price) {
                      _cachedFromPrice = price;
                      final amount =
                          BigInt.tryParse(_fromAmountController.text.trim()) ??
                          BigInt.zero;
                      if (_isFiatMode) {
                        final locale =
                            Localizations.localeOf(context).toString();
                        // A stablecoin is cut down to the cent, as the
                        // field shows it: never more than is asked.
                        final assetAmount =
                            _fromAsset == core.Asset.btc ||
                                    _fromAsset == core.Asset.lbtc
                                ? _fromAsset.formatAmount(
                                  amount.toInt(),
                                  locale: locale,
                                )
                                : SwapAmountUnits.formatShown(
                                  amount,
                                  _fromAsset,
                                  _moneyLocale,
                                );
                        final assetDisplay =
                            '$assetAmount ${_fromAsset.displayUnit}';
                        return AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: Text(
                            amount > BigInt.zero ? '≈ $assetDisplay' : '',
                            key: ValueKey('fiat_$assetDisplay'),
                            style: secondaryStyle,
                          ),
                        );
                      }
                      return Text(
                        _fiatTextOf(amount, _fromAsset, price, currencyEnum) ??
                            '—',
                        style: secondaryStyle,
                      );
                    },
                  );
                },
              ),
              const SizedBox(width: 8),
              TransparentTextButton(
                text: t.common_max,
                onPressed: () async {
                  await ref.read(swapControllerProvider.notifier).resetQuote();
                  if (!mounted) return;
                  if (_isSideshiftSwap) return _sideshiftMax(currencyEnum);
                  final balance = await _getBalanceRaw(_fromAsset);
                  if (!mounted) return;
                  _fromAmountController.text = balance.toString();
                  // The exact balance is asked; the field shows it cut
                  // down, never more than the balance.
                  final price = _cachedFromPrice;
                  final fiat =
                      _isFiatMode && price != null
                          ? _fiatTextOf(
                            balance,
                            _fromAsset,
                            price,
                            currencyEnum,
                          )
                          : null;
                  if (fiat != null) _fromAmountDecimalController.text = fiat;
                  setState(() => _useDrain = true);
                  _requestQuote();
                },
                style: theme.textTheme.labelLarge?.copyWith(
                  color: context.colors.primaryColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Main row: asset chip + amount input ────────────────────
          // Fixed height keeps the From card aligned to the To card —
          // a bare `TextField` is intrinsically taller than a `Text`
          // due to cursor/baseline padding.
          SizedBox(
            height: 36,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SvgPicture.asset(_fromAsset.iconPath, width: 28, height: 28),
                const SizedBox(width: 10),
                _CustomAssetDropdown(
                  value: _fromAsset,
                  items: fromOptions,
                  onChanged: (core.Asset? newAsset) async {
                    if (newAsset == null) return;
                    await ref
                        .read(swapControllerProvider.notifier)
                        .resetQuote();
                    if (!mounted) return;
                    ref
                        .read(sideshiftSwapQuoteControllerProvider.notifier)
                        .clear();
                    setState(() {
                      _fromAsset = newAsset;
                      _useDrain = false;
                      _hasCheckedBtcLbtcWarning = false;
                      if (_toAsset == _fromAsset) {
                        final alternatives =
                            core.Asset.values
                                .where((a) => a != _fromAsset)
                                .toList();
                        if (alternatives.isNotEmpty) {
                          _toAsset = alternatives.first;
                        }
                      }
                      _fromAmountController.text = '';
                      _fromAmountDecimalController.text = '';
                    });
                    ref.invalidate(balanceProvider(_fromAsset));
                    ref.invalidate(balanceProvider(_toAsset));
                    unawaited(_prepareSideshiftPair());
                    await _checkAndShowBtcLbtcWarning();
                  },
                ),
                Expanded(
                  child: Row(
                    // Baseline alignment so the unit suffix (e.g. USDT)
                    // sits on the same alphabetic baseline as the bold
                    // TextField content — matching the To-card layout.
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _fromAmountDecimalController,
                          keyboardType:
                              _isFiatMode
                                  ? const TextInputType.numberWithOptions(
                                    decimal: false,
                                    signed: false,
                                  )
                                  : (_fromAsset == core.Asset.btc ||
                                      _fromAsset == core.Asset.lbtc)
                                  ? const TextInputType.numberWithOptions(
                                    decimal: false,
                                  )
                                  : const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                          textAlign: TextAlign.end,
                          inputFormatters:
                              _isFiatMode
                                  ? [
                                    _FiatCentInputFormatter(
                                      currencyEnum,
                                      _moneyLocale,
                                    ),
                                  ]
                                  : (_fromAsset == core.Asset.btc ||
                                      _fromAsset == core.Asset.lbtc)
                                  ? [
                                    _IntegerThousandsFormatter(
                                      Localizations.localeOf(
                                        context,
                                      ).toString(),
                                      _moneyLocale,
                                    ),
                                  ]
                                  : [
                                    // A stablecoin is typed as the app
                                    // language writes it: `10,50` in pt-BR.
                                    DecimalAmountInputFormatter(
                                      locale: _moneyLocale,
                                      decimals: MoneyParser.decimalsOf(
                                        _fromAsset,
                                      ),
                                      marks: AmountMarks.ofAsset(_fromAsset),
                                    ),
                                  ],
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            errorBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            focusedErrorBorder: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                            fillColor: Colors.transparent,
                            filled: true,
                            hintText:
                                _isFiatMode
                                    ? _formatFiatFromCents(
                                      BigInt.zero,
                                      currencyEnum,
                                      withSymbol: true,
                                    )
                                    : '0',
                            hintStyle: theme.textTheme.titleMedium?.copyWith(
                              color: context.colors.textTertiary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onChanged: (value) {
                            if (_isSyncingDecimal) return;
                            _isSyncingDecimal = true;
                            _useDrain = false;
                            if (value.isEmpty) {
                              _fromAmountController.text = '';
                              _isSyncingDecimal = false;
                              _requestQuoteDebounced();
                              return;
                            }
                            if (_isFiatMode) {
                              // Exact base units, never through a double:
                              // the fewest worth at least the cents typed.
                              final price = _cachedFromPrice;
                              final units =
                                  price == null
                                      ? null
                                      : SwapAmountUnits.unitsFromCents(
                                        _fiatCentsOf(value),
                                        _fromAsset,
                                        price,
                                      );
                              if (units != null &&
                                  _fromAmountController.text !=
                                      units.toString()) {
                                _fromAmountController.text = units.toString();
                              }
                            } else {
                              final isBtcOrLbtc =
                                  _fromAsset == core.Asset.btc ||
                                  _fromAsset == core.Asset.lbtc;
                              BigInt? sats;
                              if (isBtcOrLbtc) {
                                // Field is formatted with thousands separators
                                // (`1,253,048`), so strip everything but digits
                                // before parsing.
                                final digits = value.replaceAll(
                                  RegExp(r'[^0-9]'),
                                  '',
                                );
                                sats = BigInt.tryParse(digits) ?? BigInt.zero;
                              } else {
                                // Exact base units, read the app language's
                                // way. Half-typed text (`10,`) is no amount
                                // yet, as an empty field.
                                sats = SwapAmountUnits.parseField(
                                  value,
                                  _fromAsset,
                                  _moneyLocale,
                                );
                              }
                              final units = sats?.toString() ?? '';
                              if (_fromAmountController.text != units) {
                                _fromAmountController.text = units;
                              }
                            }
                            _isSyncingDecimal = false;
                            _requestQuoteDebounced();
                          },
                        ),
                      ),
                      if (!_isFiatMode) ...[
                        const SizedBox(width: 6),
                        Text(
                          _fromAsset.displayUnit,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: context.colors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const _CardDivider(),
          const SizedBox(height: 10),
          _BalanceRow(asset: _fromAsset, isFiatMode: _isFiatMode),
        ],
      ),
    );
  }

  // TO card
  Widget _to(BuildContext context) {
    final t = AppLocalizations.of(context);
    final currencyEnum = ref.watch(currencyControllerProvider);
    final swapState = ref.watch(swapControllerProvider);
    final pegQuote = ref.watch(pegQuoteControllerProvider);
    final sideshiftQuote = ref.watch(sideshiftSwapQuoteControllerProvider);

    final toOptions =
        core.Asset.values.where((asset) => asset != _fromAsset).toList();

    if (!toOptions.contains(_toAsset)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setState(() {
          _toAsset = toOptions.first;
        });
      });
    }

    final locale = Localizations.localeOf(context).toString();

    String displayToAmount() {
      if (_fromAmountController.text.trim().isEmpty) return '0';

      // A peg shows what arrives after the fees, from its live quote.
      if (_isBtcLbtcSwap) {
        final quote = _pegQuoteFor(pegQuote);
        if (quote == null) return '0';
        return _toAsset.formatAmount(
          quote.estimatedReceiveSat.toInt(),
          locale: locale,
        );
      }

      // A swap through SideShift shows what its fixed quote settles.
      if (_isSideshiftSwap) {
        final quote = _sideshiftQuoteFor(sideshiftQuote);
        if (quote == null) return '0';
        return _toAsset.formatAmount(quote.settleUnits, locale: locale);
      }

      final isQuoteValid =
          swapState.lastSendAssetId == _fromAsset.id &&
          swapState.lastReceiveAssetId == _toAsset.id;
      if (!isQuoteValid) return '0';

      final amount = swapState.receiveAmount;
      if (amount == null) return '0';
      return _toAsset.formatAmount(amount, locale: locale);
    }

    // Drive shimmer / fade off the unified quote status so the
    // receive amount stays consistent with the bottom sheet's UX.
    // BTC↔LBTC follows its live peg quote instead.
    final hasFromAmount = _fromAmountController.text.trim().isNotEmpty;
    final pegRequest = _isBtcLbtcSwap ? _pegQuoteRequest() : null;
    final sideshiftRequest = _isSideshiftSwap ? _sideshiftQuoteRequest() : null;
    // A SideShift quote asked again keeps the old amounts, dimmed.
    final sideshiftLoading =
        sideshiftRequest != null &&
        sideshiftQuote.isLoadingFor(sideshiftRequest);
    final sideshiftHasQuote =
        sideshiftRequest != null &&
        sideshiftQuote.quoteFor(sideshiftRequest) != null;
    final receiveIsFetching =
        _isSideshiftSwap
            ? _sideshiftMaxInFlight || (sideshiftLoading && !sideshiftHasQuote)
            : _isBtcLbtcSwap
            ? pegRequest != null && pegQuote.isLoadingFor(pegRequest)
            : hasFromAmount && swapState.status == QuoteStatus.fetching;
    final receiveIsRefreshing =
        _isSideshiftSwap
            ? sideshiftLoading && sideshiftHasQuote
            : !_isBtcLbtcSwap &&
                hasFromAmount &&
                swapState.status == QuoteStatus.refreshing;

    final theme = Theme.of(context);

    return GlassPanel(
      padding: const EdgeInsets.all(18),
      borderRadius: _swapCardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header: label + fiat estimate ──────────────────────────
          Row(
            children: [
              _CardLabel(t.swap_you_receive),
              const Spacer(),
              FutureBuilder<Either<String, double>>(
                future: ref.watch(fiatPriceProvider(_toAsset).future),
                builder: (context, snapshot) {
                  final secondaryStyle = theme.textTheme.labelMedium?.copyWith(
                    color: context.colors.textSecondary,
                  );
                  if (_fromAmountController.text.trim().isEmpty) {
                    return Text('—', style: secondaryStyle);
                  }
                  if (_isBtcLbtcSwap) {
                    final quote = _pegQuoteFor(pegQuote);
                    final price = snapshot.data?.toNullable();
                    if (quote == null || price == null) {
                      return Text('—', style: secondaryStyle);
                    }
                    final fiat = _toAsset.toUsd(
                      quote.estimatedReceiveSat,
                      price,
                    );
                    return Text(
                      '≈ ${_formatFiatFromDouble(fiat, currencyEnum, withSymbol: true)}',
                      style: secondaryStyle,
                    );
                  }
                  if (_isSideshiftSwap) {
                    final quote = _sideshiftQuoteFor(sideshiftQuote);
                    final price = snapshot.data?.toNullable();
                    if (quote == null || price == null) {
                      return Text('—', style: secondaryStyle);
                    }
                    final fiat = _toAsset.toUsd(
                      BigInt.from(quote.settleUnits),
                      price,
                    );
                    return Text(
                      '≈ ${_formatFiatFromDouble(fiat, currencyEnum, withSymbol: true)}',
                      style: secondaryStyle,
                    );
                  }
                  final isQuoteValid =
                      swapState.lastSendAssetId == _fromAsset.id &&
                      swapState.lastReceiveAssetId == _toAsset.id;
                  if (!isQuoteValid) {
                    return Text('—', style: secondaryStyle);
                  }
                  if (!snapshot.hasData) {
                    return Text('—', style: secondaryStyle);
                  }
                  return snapshot.data!.fold(
                    (_) => Text('—', style: secondaryStyle),
                    (price) {
                      final amount = swapState.receiveAmount ?? 0;
                      if (amount == 0) {
                        return Text('—', style: secondaryStyle);
                      }
                      final usd = _toAsset.toUsd(BigInt.from(amount), price);
                      return Text(
                        '≈ ${_formatFiatFromDouble(usd, currencyEnum, withSymbol: true)}',
                        style: secondaryStyle,
                      );
                    },
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Main row: asset chip + receive amount (status-aware) ───
          // Fixed height matches the From card so the two read as a pair.
          SizedBox(
            height: 36,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SvgPicture.asset(_toAsset.iconPath, width: 28, height: 28),
                const SizedBox(width: 10),
                _CustomAssetDropdown(
                  value: _toAsset,
                  items: toOptions,
                  onChanged: (core.Asset? newAsset) async {
                    if (newAsset == null) return;
                    await ref
                        .read(swapControllerProvider.notifier)
                        .resetQuote();
                    if (!mounted) return;
                    ref
                        .read(sideshiftSwapQuoteControllerProvider.notifier)
                        .clear();
                    setState(() {
                      _toAsset = newAsset;
                      _useDrain = false;
                      _hasCheckedBtcLbtcWarning = false;
                      _fromAmountController.text = '';
                      _fromAmountDecimalController.text = '';
                    });
                    ref.invalidate(balanceProvider(_fromAsset));
                    ref.invalidate(balanceProvider(_toAsset));
                    unawaited(_prepareSideshiftPair());
                    await _checkAndShowBtcLbtcWarning();
                  },
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: AnimatedOpacity(
                      opacity: receiveIsRefreshing ? 0.55 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      child:
                          receiveIsFetching
                              ? Align(
                                alignment: Alignment.centerRight,
                                child: Shimmer.fromColors(
                                  baseColor: context.colors.baseColor,
                                  highlightColor: context.colors.highlightColor,
                                  child: Container(
                                    width: 110,
                                    height: 22,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              )
                              : Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                crossAxisAlignment: CrossAxisAlignment.baseline,
                                textBaseline: TextBaseline.alphabetic,
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayToAmount(),
                                      textAlign: TextAlign.end,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _toAsset.displayUnit,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: context.colors.textSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ],
                              ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const _CardDivider(),
          const SizedBox(height: 10),
          _BalanceRow(asset: _toAsset, isFiatMode: _isFiatMode),
        ],
      ),
    );
  }

  /// Produces the rate text rendered in [_RateIndicator]. When the
  /// receive asset is BTC/LBTC we express the right-hand side in sats
  /// (e.g. `1 USDT = 1,300 SATS`) — matches how amounts are shown in
  /// the deal cards. Otherwise the natural unit is used. The confirm
  /// sheet formats its rate the same way ([formatSwapRate]).
  String _rateLineText(double? rate) {
    if (rate == null) return '...';
    final formatted = formatSwapRate(rate, receive: _toAsset, locale: _locale);
    return '1 ${_fromAsset.ticker} = $formatted ${_toAsset.displayUnit}';
  }

  Future<void> _clearSwapFields() async {
    if (!mounted) {
      debugPrint('[Swap] Widget não montado, cancelando _clearSwapFields');
      return;
    }

    final oldFromAsset = _fromAsset;
    final oldToAsset = _toAsset;

    // A SideShift quote is used once: the next swap asks a new one.
    ref.read(sideshiftSwapQuoteControllerProvider.notifier).clear();
    setState(() {
      _fromAmountController.text = '';
      _fromAmountDecimalController.text = '';
    });

    try {
      if (!mounted) return;

      final useCase = await ref.read(refreshWalletProvider.future);
      await useCase(strategy: SyncStrategy.light);
    } catch (e, st) {
      // The swap is done; the periodic sync shows the balances anyway.
      AppLoggerService().caught('SwapScreen', 'wallet refresh failed', e,
          stackTrace: st);
    }

    if (!mounted) {
      debugPrint(
        '[Swap] Widget não montado após refresh, cancelando invalidações',
      );
      return;
    }

    try {
      ref.invalidate(allBalancesProvider);

      ref.invalidate(fiatPriceProvider(oldFromAsset));
      ref.invalidate(fiatPriceProvider(oldToAsset));
      ref.invalidate(fiatPriceProvider(_fromAsset));
      ref.invalidate(fiatPriceProvider(_toAsset));

      ref.invalidate(balanceProvider(oldFromAsset));
      ref.invalidate(balanceProvider(oldToAsset));
      ref.invalidate(balanceProvider(_fromAsset));
      ref.invalidate(balanceProvider(_toAsset));
    } catch (e, st) {
      // As above: the providers read fresh values on their next run.
      AppLoggerService().caught('SwapScreen', 'balances not invalidated', e,
          stackTrace: st);
    }
  }

  /// The balance of [asset] as the screen shows it: while the balances
  /// refresh after a sync, the last known one. A refresh reads the wallets
  /// behind a sync that may still run (up to its timeout on a slow
  /// network), and Max would do nothing until then. The core checks the
  /// real UTXOs when the swap or the peg is made.
  Future<BigInt> _getBalanceRaw(core.Asset asset) async {
    final shown = ref.read(balanceProvider(asset)).valueOrNull;
    if (shown != null) return shown.match((l) => BigInt.zero, (r) => r);
    final either = await ref.read(balanceProvider(asset).future);
    return either.match((l) => BigInt.zero, (r) => r);
  }

  Future<bool> _hasInsufficientBalance() async {
    if (_fromAmountController.text.isEmpty) return false;
    final balance = await _getBalanceRaw(_fromAsset);
    final amount =
        BigInt.tryParse(_fromAmountController.text.trim()) ?? BigInt.zero;
    return amount > balance;
  }

  /// Locale-aware sats formatting, matching the thousands separators used by
  /// the amount field itself.
  String _formatSats(BigInt sats) =>
      NumberFormat('#,##0', _locale).format(sats.toInt());

  Future<PegAmountValidation> _validatePegAmount() async {
    final results =
        await (
          ref.read(pegLimitsProvider.future),
          _getBalanceRaw(_fromAsset),
        ).wait;

    return evaluatePegAmount(
      direction:
          _fromAsset == core.Asset.btc
              ? PegDirection.pegIn
              : PegDirection.pegOut,
      amountSat: BigInt.tryParse(_fromAmountController.text.trim()),
      spendableSat: results.$2,
      limits: results.$1,
      fallbackMinimumSats: BigInt.from(_minBtcLbtcSwapSats),
      drain: _useDrain,
    );
  }

  PegDirection get _pegDirection =>
      _fromAsset == core.Asset.btc ? PegDirection.pegIn : PegDirection.pegOut;

  /// The peg on screen, or null without an amount. Max (a drain) sends the
  /// balance less the network fee, so the quote reports its amount.
  PegQuoteRequest? _pegQuoteRequest() {
    final amount = BigInt.tryParse(_fromAmountController.text.trim());
    if (!_useDrain && (amount == null || amount <= BigInt.zero)) return null;
    return PegQuoteRequest(
      direction: _pegDirection,
      amountSat: amount ?? BigInt.zero,
      drain: _useDrain,
    );
  }

  PegAmountValidation? _pegValidationFor(PegQuoteRequest request) {
    final check = _pegCheck;
    return check != null && check.request == request
        ? check.validation
        : null;
  }

  /// The live quote of the peg on screen, or null while there is none.
  PegQuote? _pegQuoteFor(PegQuoteState state) {
    final request = _pegQuoteRequest();
    return request != null && state.isReadyFor(request) ? state.quote : null;
  }

  /// What keeps the peg on screen from going on: the rules of mooze-core
  /// first, then the answer of the live quote.
  String? _pegIssue(
    AppLocalizations t,
    PegQuoteState quote,
    PegQuoteRequest request,
  ) {
    final validation = _pegValidationFor(request);
    if (validation != null && validation.showsIssue) {
      return switch (validation.issue!) {
        PegAmountIssue.belowMinimum => t.swap_min_value_sats(
          _formatSats(validation.minimumSats!),
        ),
        PegAmountIssue.aboveBalance => t.swap_insufficient_balance,
      };
    }
    return switch (quote.errorFor(request)) {
      null => null,
      PegBelowMinimum(:final minimumSat) => t.swap_min_value_sats(
        _formatSats(BigInt.from(minimumSat)),
      ),
      PegInsufficientFunds() => t.swap_insufficient_balance,
      final error => pegErrorText(t, error),
    };
  }

  /// Checks the peg on screen with the rules of mooze-core and, when it
  /// passes, asks for its live quote, as the market quote does for the
  /// other pairs. An amount that fails the rules, Max included, gets none.
  Future<void> _executePegQuoteRequest() async {
    final controller = ref.read(pegQuoteControllerProvider.notifier);
    final request = _pegQuoteRequest();
    if (request == null || !ref.read(pegsAvailableProvider)) {
      controller.clear();
      return;
    }
    final validation = await _validatePegAmount();
    if (!mounted || request != _pegQuoteRequest()) return;
    setState(() => _pegCheck = (request: request, validation: validation));
    if (!validation.isValid) {
      controller.clear();
      return;
    }
    await controller.request(request);
  }

  Future<void> _handleBtcLbtcSwap() async {
    // Taken before the first await, so a double tap opens one sheet.
    if (_pegSwapInFlight) return;
    _pegSwapInFlight = true;
    try {
      await _startBtcLbtcSwap();
    } finally {
      _pegSwapInFlight = false;
    }
  }

  Future<void> _startBtcLbtcSwap() async {
    final text = _fromAmountController.text.trim();
    final amount = BigInt.tryParse(text);

    if (!_useDrain && (amount == null || amount <= BigInt.zero)) {
      if (!mounted) return;
      AppSnackBar.warning(
        context,
        AppLocalizations.of(
          context,
        ).swap_min_amount_sats(_formatSats(BigInt.from(_minBtcLbtcSwapSats))),
      );
      return;
    }

    // A drain is checked too: the balance must reach the minimum. The core
    // checks the amount after the network fee again before it sends.
    final validation = await _validatePegAmount();
    if (!validation.isValid) {
      if (!mounted) return;
      final t = AppLocalizations.of(context);
      AppSnackBar.warning(context, switch (validation.issue) {
        PegAmountIssue.aboveBalance => t.swap_insufficient_balance,
        _ => t.swap_min_amount_sats(
          _formatSats(
            validation.minimumSats ?? BigInt.from(_minBtcLbtcSwapSats),
          ),
        ),
      });
      return;
    }

    if (!mounted) return;

    // The sheet opens on the live quote of this amount: a peg has no TTL,
    // so there is nothing to ask again. Swap is off until it is ready.
    final pegQuote = ref.read(pegQuoteControllerProvider);
    final quote = _pegQuoteFor(pegQuote);
    if (quote == null) return;

    await PegSwapHelper(context, ref).executeSwap(
      amount: amount ?? BigInt.zero,
      fromAsset: _fromAsset,
      toAsset: _toAsset,
      quote: quote,
      feeEstimate: pegQuote.feeEstimate,
      feeSpeed: pegQuote.feeSpeed,
      drain: _useDrain && _isBtcLbtcSwap,
      onSuccess: _clearSwapFields,
      onError: _clearSwapFields,
    );
  }

  /// The SideShift swap on screen, or null without an amount.
  SideshiftSwapQuoteRequest? _sideshiftQuoteRequest() {
    final pair = _sideshiftPair;
    if (pair == null) return null;
    final amount = BigInt.tryParse(_fromAmountController.text.trim());
    if (amount == null || amount <= BigInt.zero) return null;
    return SideshiftSwapQuoteRequest(pair: pair, depositUnits: amount.toInt());
  }

  /// The quote of the SideShift swap on screen, ready or asked again.
  SideshiftSwapQuote? _sideshiftQuoteFor(SideshiftSwapQuoteState state) {
    final request = _sideshiftQuoteRequest();
    return request == null ? null : state.quoteFor(request);
  }

  /// What keeps the SideShift swap on screen from going on: the limits and
  /// the balance first, then the answer of SideShift or the core.
  String? _sideshiftIssue(
    AppLocalizations t,
    SideshiftSwapQuoteState state,
    SideshiftSwapQuoteRequest request,
  ) {
    final asset = request.pair.from;
    final limits = state.limits;
    switch (state.issueFor(request)) {
      case SideshiftSwapAmountIssue.belowMinimum when limits != null:
        return t.swap_sideshift_min_amount(
          SideshiftSwapFormat.units(
            limits.minUnits,
            asset,
            _locale,
            rounding: RoundingMode.up,
          ),
        );
      case SideshiftSwapAmountIssue.aboveMaximum when limits != null:
        return t.swap_sideshift_max_amount(
          SideshiftSwapFormat.units(limits.maxUnits, asset, _locale),
        );
      case SideshiftSwapAmountIssue.aboveBalance:
        return t.swap_insufficient_balance;
      case _:
        break;
    }
    final failure = state.failureFor(request);
    return failure == null ? null : sideshiftSwapErrorText(t, failure);
  }

  /// The balance of [asset], or null when it cannot be read. A SideShift
  /// swap tells an empty wallet, which asks SideShift nothing, from an
  /// unknown balance, which the core checks.
  Future<BigInt?> _knownBalance(core.Asset asset) async {
    final shown = ref.read(balanceProvider(asset)).valueOrNull;
    if (shown != null) return shown.match((_) => null, (units) => units);
    final balance = await ref.read(balanceProvider(asset).future);
    return balance.match((_) => null, (units) => units);
  }

  /// Asks SideShift, before any amount, what every quote of the pair on
  /// screen needs, so the first quote waits for SideShift once. Without a
  /// balance to give, nothing is asked.
  Future<void> _prepareSideshiftPair() async {
    final pair = _sideshiftPair;
    if (pair == null || !ref.read(sideshiftSwapsAvailableProvider)) return;
    final balance = await _knownBalance(pair.from);
    if (!mounted || pair != _sideshiftPair || balance == BigInt.zero) return;
    ref.read(sideshiftSwapQuoteControllerProvider.notifier).prepare(pair);
  }

  /// Asks the quote of the SideShift swap on screen, with the balance of
  /// the asset given. On a test network nothing is asked.
  Future<void> _executeSideshiftQuoteRequest() async {
    final controller = ref.read(sideshiftSwapQuoteControllerProvider.notifier);
    final request = _sideshiftQuoteRequest();
    if (request == null || !ref.read(sideshiftSwapsAvailableProvider)) {
      controller.clear();
      return;
    }
    final balance = await _knownBalance(_fromAsset);
    if (!mounted || request != _sideshiftQuoteRequest()) return;
    await controller.request(request, spendableUnits: balance?.toInt());
  }

  /// Max of a SideShift swap: the core's largest deposit, its fees (the
  /// fast Bitcoin rate, or the PayJoin fee) already taken. That exact
  /// amount is quoted, with no drain. An empty wallet asks neither the
  /// core nor SideShift.
  Future<void> _sideshiftMax(Currency currency) async {
    final pair = _sideshiftPair;
    if (pair == null || !ref.read(sideshiftSwapsAvailableProvider)) return;
    if (_sideshiftMaxInFlight) return;
    final controller = ref.read(sideshiftSwapQuoteControllerProvider.notifier);
    setState(() => _sideshiftMaxInFlight = true);
    final Either<CrossChainFailure, int>? result;
    try {
      final balance = await _knownBalance(pair.from);
      if (!mounted || pair != _sideshiftPair) return;
      if (balance == BigInt.zero) {
        result = null;
      } else {
        // The permission and the limits are asked while the wallet sizes
        // the deposit, so the quote after it waits for SideShift alone.
        controller.prepare(pair);
        result = await controller.maxDeposit(pair);
      }
    } finally {
      if (mounted) setState(() => _sideshiftMaxInFlight = false);
    }
    if (!mounted || pair != _sideshiftPair) return;
    if (result == null) {
      AppSnackBar.warning(
        context,
        AppLocalizations.of(context).swap_insufficient_balance,
      );
      return;
    }
    final int units;
    switch (result) {
      case Left(:final value):
        AppSnackBar.error(
          context,
          sideshiftSwapErrorText(AppLocalizations.of(context), value),
        );
        return;
      case Right(:final value):
        units = value;
    }
    // Nothing left once the fees are paid.
    if (units <= 0) {
      AppSnackBar.warning(
        context,
        AppLocalizations.of(context).swap_insufficient_balance,
      );
      return;
    }
    final amount = BigInt.from(units);
    _fromAmountController.text = amount.toString();
    final price = _cachedFromPrice;
    final fiat =
        _isFiatMode && price != null
            ? _fiatTextOf(amount, _fromAsset, price, currency)
            : null;
    if (fiat != null) _fromAmountDecimalController.text = fiat;
    setState(() => _useDrain = false);
    _requestQuote();
  }

  Future<void> _handleSideshiftSwap() async {
    // Taken before the first await, so a double tap opens one sheet.
    if (_sideshiftSwapInFlight) return;
    _sideshiftSwapInFlight = true;
    try {
      final request = _sideshiftQuoteRequest();
      if (request == null) return;
      if (!ref.read(sideshiftSwapQuoteControllerProvider).isReadyFor(request)) {
        return;
      }
      await SideshiftSwapHelper(context, ref).executeSwap(
        request: request,
        onSuccess: _clearSwapFields,
        onError: _clearSwapFields,
      );
    } finally {
      _sideshiftSwapInFlight = false;
    }
  }

  Future<void> _checkAndShowBtcLbtcWarning() async {
    if (_hasCheckedBtcLbtcWarning) return;
    if (!_isBtcLbtcSwap) return;

    _hasCheckedBtcLbtcWarning = true;

    try {
      final service = await ref.read(
        swapOnboardingServiceFutureProvider.future,
      );

      if (!service.hasSeenBtcLbtcSwapWarning()) {
        if (!mounted || !context.mounted) return;
        await BtcLbtcSwapWarningSheet.show(context);
        await service.markBtcLbtcSwapWarningAsSeen();
      }
    } catch (e, st) {
      // Only the one-time notice: the swap screen works without it.
      AppLoggerService().caught('SwapScreen', 'BTC/L-BTC notice not checked',
          e, stackTrace: st, level: LogLevel.debug);
    }
  }

  void _toggleFiatMode() {
    if (_cachedFromPrice == null || _cachedFromPrice! <= 0) return;
    setState(() {
      _isFiatMode = !_isFiatMode;
      _convertForModeSwitch();
    });
  }

  void _convertForModeSwitch() {
    final sats =
        BigInt.tryParse(_fromAmountController.text.trim()) ?? BigInt.zero;

    if (_isFiatMode) {
      // Switching TO fiat mode: the base units in fiat, cut down.
      final price = _cachedFromPrice;
      final fiat =
          sats > BigInt.zero && price != null
              ? _fiatTextOf(
                sats,
                _fromAsset,
                price,
                ref.read(currencyControllerProvider),
              )
              : null;
      _fromAmountDecimalController.text = fiat ?? '';
    } else {
      // Switching TO asset mode: convert sats back to asset decimal.
      // Programmatic `.text = ...` assignments bypass the field's
      // `_IntegerThousandsFormatter` (formatters run on user input
      // only), so the formatting must be reapplied here — otherwise
      // toggling fiat off would drop the locale-aware thousands
      // separators and the user would see "1312123" instead of
      // "1,312,123". Mirrors the path in `_syncDecimalFromAmount`.
      final text = _fromAmountController.text.trim();
      if (text.isEmpty) {
        _fromAmountDecimalController.text = '';
      } else {
        final amount = BigInt.tryParse(text);
        if (amount != null && amount > BigInt.zero) {
          final isBtcOrLbtc =
              _fromAsset == core.Asset.btc || _fromAsset == core.Asset.lbtc;
          if (isBtcOrLbtc) {
            _fromAmountDecimalController.text = NumberFormat(
              '#,##0',
              _locale,
            ).format(amount.toInt());
          } else {
            _fromAmountDecimalController.text = SwapAmountUnits.formatField(
              amount,
              _fromAsset,
              _moneyLocale,
            );
          }
        } else {
          _fromAmountDecimalController.text = '';
        }
      }
    }
  }

  Future<void> _executeQuoteRequest() async {
    if (!mounted) return;
    if (_isBtcLbtcSwap) return _executePegQuoteRequest();
    if (_isSideshiftSwap) return _executeSideshiftQuoteRequest();

    final amount = BigInt.tryParse(_fromAmountController.text.trim());

    if (amount == null || amount <= BigInt.zero) return;

    await ref
        .read(swapControllerProvider.notifier)
        .startQuote(
          sendAsset: _fromAsset.id,
          receiveAsset: _toAsset.id,
          amount: amount,
        );
  }

  void _requestQuote() {
    _debounce?.cancel();
    unawaited(_executeQuoteRequest());
  }

  void _requestQuoteDebounced() {
    _debounce?.cancel();
    // A peg or SideShift quote answers one amount: the screen drops the old
    // one at once, so Swap stays off until the new amount is priced.
    if (_isBtcLbtcSwap || _isSideshiftSwap) setState(() {});

    _debounce = Timer(
      const Duration(milliseconds: 800),
      () => unawaited(_executeQuoteRequest()),
    );
  }
}

/// Minimal rate indicator rendered between the To card and the confirm
/// button. Mirrors `_ExpirationIndicator` in the confirm-swap sheet:
/// a small filling progress ring (driven by the quote TTL) + the
/// inline rate text + a refresh affordance. Tapping anywhere requests
/// a fresh quote. The ring's tone color escalates with remaining time
/// (green / amber / red) so the two screens speak the same visual
/// language about quote freshness.
class _RateIndicator extends StatelessWidget {
  final int? remainingMs;
  final int? totalMs;
  final bool showShimmer;
  final String rateText;
  final Future<void> Function() onTap;

  const _RateIndicator({
    required this.remainingMs,
    required this.totalMs,
    required this.showShimmer,
    required this.rateText,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _toneColor(
      remainingMs,
      theme.colorScheme,
      context.appColors.warning,
    );

    // Fills from 0 → 1 as the TTL drains.
    final progress =
        (remainingMs == null || totalMs == null || totalMs == 0)
            ? null
            : (1.0 - (remainingMs! / totalMs!)).clamp(0.0, 1.0);
    final isLoading = showShimmer || remainingMs == null;

    return Center(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onTap(),
          borderRadius: BorderRadius.circular(999),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    value: isLoading ? null : progress,
                    strokeWidth: 2,
                    backgroundColor: color.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(color),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  rateText,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.refresh_rounded, size: 14, color: color),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static Color _toneColor(int? remainingMs, ColorScheme cs, Color warning) {
    final r = remainingMs ?? 0;
    if (r >= 10000) return cs.tertiary;
    if (r >= 5000) return warning;
    return cs.error;
  }
}

enum _StatusTone { info, warning, error }

/// Tone-aware status banner used on the swap screen for transient
/// notices (utxo busy, insufficient balance, generic errors). Visual
/// language mirrors the confirm-sheet's `_StaleBanner` / `_ErrorCard`
/// for cross-screen consistency. Tone colors derive from theme tokens
/// so light/dark both look right.
class _StatusBanner extends StatelessWidget {
  final _StatusTone tone;
  final IconData icon;
  final String message;

  const _StatusBanner({
    required this.tone,
    required this.icon,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (tone) {
      _StatusTone.info => theme.colorScheme.primary,
      _StatusTone.warning => context.appColors.warning,
      _StatusTone.error => theme.colorScheme.error,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// How the swap screen writes an amount in [currency]: `1.234,56` in reais,
/// `1,234.56` in dollars.
MoneyLocale _moneyLocaleForCurrency(Currency currency) {
  switch (currency) {
    case Currency.brl:
      return MoneyLocale.ptBr;
    case Currency.usd:
      return MoneyLocale.en;
  }
}

String _symbolForCurrency(Currency currency) {
  switch (currency) {
    case Currency.brl:
      return r'R$';
    case Currency.usd:
      return r'$';
  }
}

String _formatFiatFromCents(
  BigInt cents,
  Currency currency, {
  bool withSymbol = false,
}) {
  final body = MoneyParser.formatUnits(
    cents,
    decimals: MoneyParser.centsDecimals,
    locale: _moneyLocaleForCurrency(currency),
    minFractionDigits: MoneyParser.centsDecimals,
  );
  return withSymbol ? '${_symbolForCurrency(currency)}$body' : body;
}

/// [units] of [asset] in [currency] at [price], with the symbol, as the
/// fiat mode writes an amount: cut down to the cent, never more than they
/// are worth, and `< R$0,01` above zero and below a cent. Null when [price]
/// cannot convert.
String? _fiatTextOf(
  BigInt units,
  core.Asset asset,
  double price,
  Currency currency,
) {
  final cents = SwapAmountUnits.centsFromUnits(units, asset, price);
  if (cents == null) return null;
  if (cents == BigInt.zero && units > BigInt.zero) {
    return BelowCent.text(
      _moneyLocaleForCurrency(currency),
      symbol: _symbolForCurrency(currency),
    );
  }
  return _formatFiatFromCents(cents, currency, withSymbol: true);
}

String _formatFiatFromDouble(
  double value,
  Currency currency, {
  bool withSymbol = false,
}) {
  final cents = BigInt.from((value * 100).round());
  return _formatFiatFromCents(cents, currency, withSymbol: withSymbol);
}

/// Cents of [text], the fiat field as [_FiatCentInputFormatter] writes it.
BigInt _fiatCentsOf(String text) {
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  return digits.isEmpty ? BigInt.zero : BigInt.parse(digits);
}

/// Locale-aware thousands-separator formatter for integer sat amounts
/// (used when the From field is in asset mode and the asset is BTC or
/// LBTC). Strips non-digits from the buffer, re-formats with the
/// active locale, and collapses the cursor to the end so editing
/// remains predictable.
///
/// A paste is a whole number of sats, read the way [language] writes
/// amounts ([PastedAmount]), without its spaces and a `sats` mark; one with
/// decimals, or that is not an amount, keeps the field as it was.
class _IntegerThousandsFormatter extends TextInputFormatter {
  final String locale;
  final MoneyLocale language;
  const _IntegerThousandsFormatter(this.locale, this.language);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final pasted = PastedAmount.textOf(oldValue, newValue);
    if (pasted != null) {
      final sats = PastedAmount.parse(
        pasted,
        decimals: 0,
        language: language,
        marks: AmountMarks.sats,
      );
      if (sats == null) return oldValue;
      return _written(sats.toInt());
    }
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const TextEditingValue(text: '');
    return _written(int.tryParse(digits) ?? 0);
  }

  TextEditingValue _written(int value) {
    final formatted = NumberFormat('#,##0', locale).format(value);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

/// Fills a fiat amount from the right, as `R$1.234,56`: each digit typed
/// comes in as the last cent.
///
/// A paste is a whole amount ([PastedAmount]): `950` is R$950,00. It is
/// read the way [language] writes amounts, then the way the field shows
/// them in [currency], without its spaces and the marks of [currency] (so
/// the field's own `R$1.234,56` pastes back). A paste that is not an amount
/// keeps the field as it was.
class _FiatCentInputFormatter extends TextInputFormatter {
  final Currency currency;
  final MoneyLocale language;

  const _FiatCentInputFormatter(this.currency, this.language);

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // A field that shows an amount below a cent, `< R$0,01`, starts over.
    final fresh = BelowCent.editOf(oldValue, newValue);
    if (fresh != null) return formatEditUpdate(TextEditingValue.empty, fresh);
    final BigInt cents;
    final pasted = PastedAmount.textOf(oldValue, newValue);
    if (pasted != null) {
      final read = PastedAmount.parse(
        pasted,
        decimals: MoneyParser.centsDecimals,
        language: language,
        shown: _moneyLocaleForCurrency(currency),
        marks: AmountMarks.ofCurrency(currency),
      );
      if (read == null) return oldValue;
      cents = read;
    } else {
      final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.isEmpty) {
        return const TextEditingValue(text: '');
      }
      cents = BigInt.tryParse(digits) ?? BigInt.zero;
    }
    final formatted = _formatFiatFromCents(cents, currency, withSymbol: true);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

/// Corner radius of the swap-screen From/To cards.
///
/// The cards are Liquid Glass panels on the screen backdrop. They have no
/// backdrop blur, because the backdrop does not move.
const _swapCardRadius = BorderRadius.all(Radius.circular(18));

/// Small uppercase label rendered at the top of a swap card (e.g.
/// "VOCÊ ENVIA"). Matches the `_AmountRow` label treatment in the
/// confirm sheet.
class _CardLabel extends StatelessWidget {
  final String text;
  const _CardLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        color: context.colors.textSecondary,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _BalanceRow extends ConsumerWidget {
  final core.Asset asset;

  /// When `true`, the available balance is rendered in the active fiat
  /// currency (mirroring the From/To amount fields). Falls back to the
  /// asset amount when no quote is available so the row never blanks out.
  final bool isFiatMode;
  const _BalanceRow({required this.asset, this.isFiatMode = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final balanceAsync = ref.watch(balanceProvider(asset));
    final locale = Localizations.localeOf(context).toString();
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      color: context.colors.textTertiary,
    );
    final valueStyle = theme.textTheme.labelMedium?.copyWith(
      color: context.colors.textSecondary,
      fontWeight: FontWeight.w600,
    );

    // Only subscribe to the quote/currency in fiat mode so asset-mode rows
    // don't rebuild on every price tick.
    final currency = isFiatMode ? ref.watch(currencyControllerProvider) : null;
    final fiatPrice =
        isFiatMode
            ? ref.watch(fiatPriceProvider(asset)).valueOrNull?.toNullable()
            : null;

    String body(BigInt balance) {
      if (currency != null && fiatPrice != null) {
        // Cut down: never more than the balance.
        final fiat = _fiatTextOf(balance, asset, fiatPrice, currency);
        if (fiat != null) return fiat;
      }
      // A stablecoin is cut down to the cent, as Max shows it.
      final amount =
          asset == core.Asset.btc || asset == core.Asset.lbtc
              ? asset.formatAmount(balance.toInt(), locale: locale)
              : SwapAmountUnits.formatShown(
                balance,
                asset,
                MoneyLocale.of(locale),
              );
      return '$amount ${asset.displayUnit}';
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(t.wallet_balance_available, style: labelStyle),
        balanceAsync.when(
          skipLoadingOnReload: true,
          data:
              (either) => either.fold(
                (_) => Text('—', style: valueStyle),
                (balance) => Text(body(balance), style: valueStyle),
              ),
          loading: () => Text('—', style: valueStyle),
          error: (_, _) => Text('—', style: valueStyle),
        ),
      ],
    );
  }
}

/// Thin divider used inside swap cards. Tunes alpha per theme to land
/// at the same perceived weight in light and dark.
class _CardDivider extends StatelessWidget {
  const _CardDivider();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final alpha = theme.brightness == Brightness.dark ? 0.65 : 0.45;
    return Divider(
      height: 1,
      thickness: 1,
      color: theme.colorScheme.outline.withValues(alpha: alpha),
    );
  }
}

/// Tappable swap-direction toggle rendered between the From and To
/// cards. Uses the brand SVG icon (`assets/icons/menu/swap.svg`) inside
/// a generous tap target — preferred over Material's
/// `Icons.swap_vert_rounded` because it carries the app's visual
/// language.
/// Visual separator rendered between the From and To cards.
///
/// Layout mirrors the internal divider inside the bottom-sheet deal
/// card: a horizontal hairline on each side of a primary-tinted
/// circular chip that carries the brand SVG swap icon. Tapping the
/// whole strip swaps the asset direction — the chip itself is the
/// obvious affordance but the full row is the hit target so the user
/// doesn't have to aim precisely.
///
/// On every tap the chip bounces (scale 1.0 → 0.85 → 1.0) and the
/// inner icon rotates an additional 180°. Consecutive taps accumulate
/// turns so the spin keeps the same direction rather than snapping
/// back, which reinforces the "swap happened" gesture.
class _SwapDirectionChip extends StatefulWidget {
  final VoidCallback onTap;

  /// The key of the circle alone, for the guided tour to point at it.
  final Key? circleKey;

  const _SwapDirectionChip({required this.onTap, this.circleKey});

  @override
  State<_SwapDirectionChip> createState() => _SwapDirectionChipState();
}

class _SwapDirectionChipState extends State<_SwapDirectionChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Animation<double> _turns = const AlwaysStoppedAnimation<double>(0);
  Animation<double> _scale = const AlwaysStoppedAnimation<double>(1);
  double _accumulatedTurns = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTap() {
    final start = _accumulatedTurns;
    _accumulatedTurns += 0.5;
    _turns = Tween<double>(
      begin: start,
      end: _accumulatedTurns,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _scale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.0,
          end: 0.85,
        ).chain(CurveTween(curve: Curves.easeOut)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 0.85,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 65,
      ),
    ]).animate(_controller);
    _controller
      ..reset()
      ..forward();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dividerColor = theme.colorScheme.outline;

    return GestureDetector(
      onTap: _handleTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            // Expanded(child: Divider(color: dividerColor, height: 1)),
            Expanded(child: Divider(color: dividerColor, height: 8)),
            const SizedBox(width: 12),
            ScaleTransition(
              scale: _scale,
              // A glass circle, like the wallet actions. The brand color
              // stays on the icon.
              child: SizedBox.square(
                key: widget.circleKey,
                dimension: 40,
                child: LiquidGlass(
                  blurBackdrop: false,
                  child: Center(
                    child: RotationTransition(
                      turns: _turns,
                      child: const _SwapIcon(),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Divider(color: dividerColor, height: 8)),
          ],
        ),
      ),
    );
  }
}

class _SwapIcon extends StatelessWidget {
  const _SwapIcon();

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/icons/menu/swap.svg',
      width: 18,
      height: 18,
    );
  }
}

class _FiatModeSwitch extends StatelessWidget {
  final bool isFiatMode;
  final String currencyIcon;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _FiatModeSwitch({
    required this.isFiatMode,
    required this.currencyIcon,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final labelColor =
        !enabled
            ? context.colors.textTertiary
            : isFiatMode
            ? context.colors.primaryColor
            : context.colors.textSecondary;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            style: Theme.of(context).textTheme.labelLarge!.copyWith(
              color: labelColor,
              fontWeight: FontWeight.w600,
            ),
            child: Text(currencyIcon),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 44,
            height: 28,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch.adaptive(
                value: isFiatMode,
                onChanged: enabled ? onChanged : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomAssetDropdown extends StatefulWidget {
  final core.Asset value;
  final List<core.Asset> items;
  final ValueChanged<core.Asset?> onChanged;

  const _CustomAssetDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  State<_CustomAssetDropdown> createState() => _CustomAssetDropdownState();
}

class _CustomAssetDropdownState extends State<_CustomAssetDropdown> {
  bool _isOpen = false;
  OverlayEntry? _overlayEntry;
  final LayerLink _layerLink = LayerLink();
  final GlobalKey _key = GlobalKey();

  @override
  void dispose() {
    _overlayEntry?.remove();
    super.dispose();
  }

  void _toggleDropdown() {
    if (_isOpen) {
      _closeDropdown();
    } else {
      _openDropdown();
    }
  }

  void _openDropdown() {
    _overlayEntry = _createOverlayEntry();
    Overlay.of(context).insert(_overlayEntry!);
    setState(() {
      _isOpen = true;
    });
  }

  void _closeDropdown() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    setState(() {
      _isOpen = false;
    });
  }

  OverlayEntry _createOverlayEntry() {
    final RenderBox renderBox =
        _key.currentContext!.findRenderObject() as RenderBox;
    final size = renderBox.size;
    final Offset position = renderBox.localToGlobal(Offset.zero);
    final screenSize = MediaQuery.of(context).size;

    final spaceBelow = screenSize.height - position.dy - size.height;
    final itemHeight = 44.0;
    final maxItems = widget.items.length;
    final idealHeight = maxItems * itemHeight;
    final maxHeight = idealHeight < spaceBelow ? idealHeight : spaceBelow - 20;

    final spaceRight = screenSize.width - position.dx;
    final dropdownWidth = spaceRight > 200 ? 200.0 : spaceRight - 20;

    return OverlayEntry(
      builder:
          (context) => GestureDetector(
            onTap: _closeDropdown,
            behavior: HitTestBehavior.translucent,
            child: Stack(
              children: [
                Positioned(
                  left: position.dx,
                  top: position.dy + size.height + 4.0,
                  child: GestureDetector(
                    onTap: () {},
                    // An opaque glass menu: it covers the card below it.
                    child: LiquidGlass(
                      borderRadius: BorderRadius.circular(12),
                      blurBackdrop: false,
                      opaque: true,
                      child: Material(
                        type: MaterialType.transparency,
                        child: Container(
                          width: dropdownWidth,
                          constraints: BoxConstraints(
                            maxHeight: maxHeight > 0 ? maxHeight + 10 : 100,
                          ),
                          child: ListView(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            children:
                                widget.items.map((core.Asset asset) {
                                  return InkWell(
                                    onTap: () {
                                      widget.onChanged(asset);
                                      _closeDropdown();
                                    },
                                    child: Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 12,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SvgPicture.asset(
                                            asset.iconPath,
                                            width: 20,
                                            height: 20,
                                          ),
                                          const SizedBox(width: 12),
                                          Flexible(
                                            child: Text(
                                              asset.ticker,
                                              style: const TextStyle(
                                                fontSize: 16,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: GestureDetector(
        key: _key,
        onTap: _toggleDropdown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.value.ticker,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(width: 5),
            SvgPicture.asset('assets/icons/menu/arrow_down.svg'),
          ],
        ),
      ),
    );
  }
}
