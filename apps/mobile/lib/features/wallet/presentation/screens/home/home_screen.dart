import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/transaction_list.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_entry_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/portfolio_history_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/all_assets/all_assets_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/asset_section.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/balance_hero.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/home_action_row.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/home/home_tour.dart';
import 'package:mooze_mobile/features/wallet/routes.dart'
    show PageVisibilityProvider;
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/shared/widgets/update_notification_widget.dart';
import 'package:mooze_mobile/shared/security/device_integrity_warning.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/motion/staggered_entrance.dart';
import 'package:mooze_mobile/shared/providers/update_provider.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' hide balanceProvider;
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_freshness_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/sync_retry.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/providers/app_logger_provider.dart';
import 'package:mooze_mobile/shared/authentication/widgets/auth_initializer_widget.dart';
import 'package:mooze_mobile/shared/widgets/background_sync_indicator.dart';
import 'package:mooze_mobile/shared/widgets/refresh_scroll_view.dart';
import 'package:mooze_mobile/shared/widgets/status_island.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_price_info_overlay.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/status_indicators.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/sync_error_indicator.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link_consumer.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/cached_data_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/market_history_provider.dart';
import '../../widgets/widgets.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/unreadable_operation_notice.dart';

/// Side margin of the home content.
const double _homeMargin = 20;

/// Transactions of the preview of a wide tablet, beside the wallet.
const int _wideTransactionPreview = 15;

/// Index of the home in the tab pager.
const int _homePageIndex = 0;

/// Number of sections of the staggered entrance of the home.
const int _homeSections = 5;

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _pull = PullRefreshController();
  Stopwatch? _mountStopwatch;
  int _buildCount = 0;

  /// The guided tour of the home, and the one on screen, if any.
  final _tour = HomeTour();
  GuidedTour? _tourShown;

  /// Set from the moment the tour is asked for until it ends. The light
  /// does not follow a jump, so the banners that come and go above the
  /// balance stay out meanwhile.
  bool _touring = false;

  /// Set while the tour waits for the entrance of the home to end.
  bool _tourWaiting = false;

  /// The position of the tab pager: the tour starts once the home stands
  /// still in it.
  ValueNotifier<double>? _pageFloat;

  @override
  void initState() {
    super.initState();
    _mountStopwatch = Stopwatch()..start();

    // Two-phase initial load. Phase 1 runs after the first frame and
    // touches only the V2 transaction notifier gate — cheap, non-blocking,
    // required for confirmation modals. Phase 2 (deferred ~250ms) prefetches
    // the price-history cache (the only cache provider actually consumed
    // by the home tree, via AssetGraphCard) and kicks the update check.
    // Balances/transactions are NOT touched here — they're driven by
    // `totalWalletValueProvider` (header) and `v2LegacyTransactionsProvider`
    // (list) which subscribe themselves the moment those widgets mount.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markNotifierHomeReached();
      _logMountTime();
      _scheduleDeferredLoads();
    });
  }

  void _openPix() => context.go('/pix');

  /// Open the V2 transaction notifier's home-reached gate. Sticky for
  /// the session — flips `homeReached=true` so any pending or future
  /// confirmation events can surface as modals. Without this call the
  /// notifier holds events forever and the user never sees them.
  ///
  /// Best-effort: if the notifier is not yet constructed (rare race
  /// when /home is the first route the V2 boot resolves to), the
  /// future eventually completes and the call lands.
  void _markNotifierHomeReached() {
    ref
        .read(transactionNotifierProvider.future)
        .then((notifier) {
          notifier.setHomeReached();
        })
        .catchError((Object e, StackTrace st) {
          // The notifier failed to build: no confirmation modal shows until
          // it does, and the next foreground signal tries again.
          AppLoggerService().caught(
            'HomeScreen',
            'transaction notifier not reached',
            e,
            stackTrace: st,
          );
        });
  }

  void _logMountTime() {
    final sw = _mountStopwatch;
    if (sw == null) return;
    sw.stop();
    final ms = sw.elapsedMilliseconds;
    final logger = ref.read(appLoggerProvider);
    logger.info('HomeScreen', 'first-frame ready in ${ms}ms');
    _mountStopwatch = null;
  }

  /// Defers the version-update check off the first frame. Price-history
  /// prefetch is NOT scheduled here — `AssetGraphCard.build` already
  /// triggers `fetchAssetPriceHistory(asset)` itself on a cache miss
  /// via its own post-frame callback, so duplicating the call here only
  /// causes redundant network work. Balances and transactions are
  /// driven by `totalWalletValueProvider` / `v2LegacyTransactionsProvider`
  /// which subscribe themselves when the header / list widgets mount.
  void _scheduleDeferredLoads() {
    Future.delayed(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      _loadInitialData();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pageFloat = PageVisibilityProvider.pageFloatOf(context);
    if (!identical(pageFloat, _pageFloat)) {
      _pageFloat?.removeListener(_onPageFloat);
      _pageFloat = pageFloat;
      _pageFloat?.addListener(_onPageFloat);
    }
    // A page pushed over the home (a payment link, a confirmation) hides
    // it, not the tour, which sits above the whole app: the tour goes, and
    // waits for the home to come back. A sheet the tour opened stays.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (!current && !_tour.sheetOpen) _dismissTour(rebuild: false);
    if (current) _startTourWhenDue();
  }

  @override
  void dispose() {
    _pageFloat?.removeListener(_onPageFloat);
    // The pager keeps no tab alive: leaving the home disposes it, and its
    // tour closes unseen, to show again on the next visit.
    _dismissTour(rebuild: false);
    _pull.dispose();
    super.dispose();
  }

  void _onPageFloat() {
    final page = _pageFloat?.value;
    if (page == null || !mounted) return;
    if (_homeStandsStill(page)) _startTourWhenDue();
  }

  bool _homeStandsStill(double page) => (page - _homePageIndex).abs() < 0.001;

  /// Whether the tour may show now: a new wallet asked for it, it was not
  /// seen, and the home stands still in the main pager with nothing over
  /// it. Without the pager, it never starts by itself.
  bool _tourWanted() {
    final page = _pageFloat?.value;
    return page != null &&
        _homeStandsStill(page) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        ref.read(guidedTourDueProvider(HomeTour.id)) &&
        !ref.read(guidedTourSeenProvider(HomeTour.id));
  }

  /// Shows the guided tour after a new wallet, once the entrance of the
  /// home has played: it points at widgets in their places.
  void _startTourWhenDue() {
    if (_touring || _tourWaiting || !_tourWanted()) return;
    _tourWaiting = true;
    Future.delayed(
      Motion.of(context, Motion.staggeredEntrance(_homeSections)),
      () {
        _tourWaiting = false;
        if (!mounted || _touring || !_tourWanted()) return;
        _showTour();
      },
    );
  }

  /// The banners leave first, and the light comes in the next frame, with
  /// every widget in its place. Ending the tour, by its last step or by
  /// "Skip", marks it seen and brings them back.
  void _showTour() {
    setState(() => _touring = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_touring || _tourShown != null) return;
      _tourShown = GuidedTour.show(
        context,
        steps: _tour.steps(
          AppLocalizations.of(context),
          firstAsset: ref.read(favoriteAssetsProvider).firstOrNull,
        ),
        onEnd: (_) {
          _tourShown = null;
          if (!mounted) return;
          setState(() => _touring = false);
          unawaited(
            ref.read(guidedTourSeenProvider(HomeTour.id).notifier).markSeen(),
          );
          unawaited(
            ref.read(guidedTourDueProvider(HomeTour.id).notifier).clear(),
          );
        },
      );
    });
  }

  /// Closes the tour unseen: the user did not end it, so it shows again
  /// on the next visit. [rebuild] is false where a build follows anyway.
  void _dismissTour({bool rebuild = true}) {
    if (!_touring) return;
    _tourShown?.dismiss();
    _tourShown = null;
    if (rebuild && mounted) {
      setState(() => _touring = false);
    } else {
      _touring = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Lightweight rebuild counter — fires periodically so a rebuild
    // storm is visible in the log feed without flooding on every
    // build (e.g. each balance/sync tick).
    _buildCount++;
    if (_buildCount % 10 == 0) {
      ref
          .read(appLoggerProvider)
          .info('HomeScreen', 'rebuild count: $_buildCount');
    }

    // Stale-while-revalidate: split the boot loader from the data loader.
    // The sync pill of the status island shows only while the wallet opens
    // (`readyAt == null`), the first time or in a retry of a failed boot,
    // OR while a background sync is actively running. After first ready,
    // re-entering the screen renders cached holdings/transactions
    // immediately because the underlying providers are no longer
    // `.autoDispose` and consumers use `skipLoadingOnRefresh: true`.
    // A failed boot ends the pill: the supervisor retries it by itself.
    final isLoadingData = ref.watch(walletLoadingProvider);

    // A tablet keeps the content at a readable width, centred; a wide one
    // splits it into two columns. A phone keeps its margin.
    final twoColumns = AdaptiveLayout.twoColumns(context);
    final gutter = AdaptiveLayout.gutterFor(
      MediaQuery.sizeOf(context).width,
      maxWidth: twoColumns
          ? AdaptiveLayout.twoColumnWidth
          : AdaptiveLayout.singleColumnWidth,
      gutter: _homeMargin,
    );
    final balance = Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: KeyedSubtree(
        key: _tour.balance,
        child: BalanceHero(
          onVariationTap: showPortfolioHistorySheet,
          variationKey: _tour.change,
        ),
      ),
    );
    final actions = Padding(
      padding: const EdgeInsets.only(bottom: 32),
      child: KeyedSubtree(
        key: _tour.actions,
        child: _buildActionButtons(context, onMore: _openMoreSheet),
      ),
    );
    final assets = AssetSection(firstRowKey: _tour.asset, wide: twoColumns);
    // A wide tablet has room beside the wallet for more of its activity.
    final transactions = TransactionSection(
      headerKey: _tour.transactions,
      previewLimit: twoColumns
          ? _wideTransactionPreview
          : TransactionList.defaultPreviewLimit,
    );

    // Payment links opened from outside open the send flow from here.
    return PendingPaymentLinkConsumer(
      child: AuthInitializerWidget(
        child: BackgroundSyncIndicator(
          child: Scaffold(
            // Debug-only entry point: long-press to open the raw-tx dump
            // (BDK + LWK + Breez + V2 store), tap to open the swap
            // simulator. Compiled out of release builds via `kDebugMode`.
            floatingActionButton: kDebugMode
                ? FloatingActionButton.small(
                    heroTag: 'dev-tools',
                    tooltip: 'Tap: swap simulator · Long-press: raw tx dump',
                    backgroundColor: Colors.deepPurple,
                    onPressed: () => context.push('/dev/swap-simulator'),
                    child: GestureDetector(
                      onLongPress: () => context.push('/dev/raw-tx-dump'),
                      child: const Icon(Icons.bug_report, color: Colors.white),
                    ),
                  )
                : null,
            floatingActionButtonLocation: FloatingActionButtonLocation.startTop,
            body: Stack(
              children: [
                // The shared backdrop of the main screens. The status bar area
                // shows its top.
                const Positioned.fill(child: AppBackdrop()),
                PlatformSafeArea(
                  iosTop: true,
                  androidTop: true,
                  androidBottom: false,
                  child: RefreshScrollView(
                    controller: _pull,
                    onRefresh: _refreshData,
                    padding: EdgeInsets.symmetric(horizontal: gutter),
                    child: StaggeredEntrance(
                      sessionKey: HomeScreen,
                      sections: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LogoHeader(
                              // The whole corner, which the island fills
                              // only while it has something to say.
                              status: SizedBox.expand(
                                key: _tour.status,
                                child: _buildStatusIsland(
                                  context,
                                  loading: isLoadingData,
                                ),
                              ),
                            ),
                            // Out of the layout while the tour shows, and
                            // kept alive for when it ends.
                            Offstage(
                              offstage: _touring,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  StatusIndicators(onRetrySync: _retrySync),
                                  const PendingOperationBanner(),
                                  const UnreadableOperationNotice(),
                                  UpdateNotificationWidget(),
                                  const DeviceIntegrityBanner(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                          ],
                        ),
                        if (twoColumns)
                          // A wide tablet: the wallet on the left, its
                          // activity beside it.
                          Padding(
                            padding: const EdgeInsets.only(bottom: 120),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [balance, actions, assets],
                                  ),
                                ),
                                const SizedBox(width: AdaptiveLayout.columnGap),
                                Expanded(child: transactions),
                              ],
                            ),
                          )
                        else ...[
                          balance,
                          actions,
                          assets,
                          Padding(
                            padding: const EdgeInsets.only(bottom: 120),
                            child: transactions,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The status island in the corner of the header: offline, loading, and
  /// a failed sync. It is the indicator of the pull-to-refresh too: a pull
  /// brings the loading part in, and the refresh keeps it.
  Widget _buildStatusIsland(BuildContext context, {required bool loading}) {
    final t = AppLocalizations.of(context);
    final offline = ref.watch(isUsingCacheProvider);
    final syncError = ref.watch(syncErrorVisibleProvider);
    return ListenableBuilder(
      listenable: _pull,
      builder: (context, _) => StatusIsland(
        alignment: Alignment.centerRight,
        offline: offline,
        loading: loading || _pull.refreshing,
        pull: _pull.progress,
        loadingLabel: t.status_island_sync,
        loadingSemanticsLabel: t.wallet_import_msg_loading_transactions,
        syncError: syncError,
        syncErrorLabel: t.status_island_sync_error,
        syncErrorSemanticsLabel: t.sync_error_dialog_title,
        onOfflineTap: () => OfflinePriceInfoOverlay.show(context),
        onSyncErrorTap: () =>
            showSyncErrorSheet(context, ref, onRetry: _retrySync),
      ),
    );
  }

  /// Checks the session again and reloads the data, after a failed sync.
  void _retrySync() {
    recheckSession(ref);
    _refreshData();
  }

  /// Opens the More sheet.
  void _openMoreSheet() {
    final t = AppLocalizations.of(context);
    showHomeMoreSheet(
      context,
      actions: [
        HomeMoreAction(
          label: t.wallet_more_buy_pix,
          svgAsset: 'assets/icons/menu/navigation/pix.svg',
          onSelected: _openPix,
        ),
        HomeMoreAction(
          label: t.wallet_transactions_section_title,
          icon: Icons.receipt_long_outlined,
          onSelected: () => context.push('/transactions-history'),
        ),
        HomeMoreAction(
          label: t.wallet_assets_section_title,
          svgAsset: 'assets/icons/menu/navigation/asset.svg',
          onSelected: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const AllAssetsScreen()),
            );
          },
        ),
      ],
    );
  }

  void _loadInitialData() {
    final updateNotifier = ref.read(updateNotifierProvider.notifier);
    updateNotifier.checkForUpdates();

    // The market sheet charts open from cache. Favorites come first: the
    // home rows open them. The prefetch skips fresh histories and runs
    // one request at a time, off the first frame.
    final favorites = ref.read(favoriteAssetsProvider);
    prefetchMarketHistory(ref, [
      ...favorites,
      ...ref.read(allAssetsProvider).where((a) => !favorites.contains(a)),
    ]);
  }

  Future<void> _refreshData() async {
    try {
      // Phase 2.3.3: routes through V2 `RefreshWalletUseCase(strategy: full)`.
      // Single-flight + mutex protection on the orchestrator side means
      // a concurrent periodic tick is automatically deduped — no
      // explicit `isSyncing` gate needed at the UI layer.
      final useCase = await ref.read(refreshWalletProvider.future);
      // The 24 h histories of the asset rows. One that failed offline
      // loads again; one that fails now keeps the history it had.
      final histories = ref
          .read(assetPriceHistoryCacheProvider)
          .priceHistory
          .keys
          .toList();

      await Future.wait([
        useCase(strategy: SyncStrategy.full),
        ref.read(priceQuotesProvider.notifier).refresh(),
        ref.read(assetPriceHistoryCacheProvider.notifier).refresh(histories),
      ]);
    } catch (e, st) {
      // A pull to refresh only asks sooner: the sync state shows its own
      // failures, and the periodic sync runs anyway.
      AppLoggerService().caught(
        'HomeScreen',
        'pull to refresh failed',
        e,
        stackTrace: st,
      );
    }
  }
}

Widget _buildActionButtons(
  BuildContext context, {
  required VoidCallback onMore,
}) {
  // Send and Receive offer the cross-chain flows only where they are on;
  // elsewhere they open the Liquid flows, as before. Only the row rebuilds
  // when the networks load.
  return Consumer(
    builder: (context, ref, _) {
      final networks =
          ref.watch(crossChainNetworksProvider).valueOrNull ?? const [];
      return HomeActionRow(
        onSend: () {
          openSendEntry(context, networks);
        },
        onReceive: () {
          openReceiveEntry(context, networks);
        },
        onSwap: () {
          context.go('/swap');
        },
        onMore: onMore,
      );
    },
  );
}
