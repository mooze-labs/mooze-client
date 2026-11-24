import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/pix_hub_screen.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/main_settings_screen.dart';
import 'package:mooze_mobile/features/swap/presentation/screens/swap_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/converting_details_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/dev/raw_tx_dump_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/dev/swap_simulator_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/holding_asset/holding_asset_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/home/home_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/new_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/qr_scanner_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_onchain_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/receive_funds/receive_funds_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/receive_funds/receive_qr_screen.dart';
import 'package:mooze_mobile/shared/widgets/bottom_nav_bar/custom_bottom_nav_bar.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/shared/user/widgets/user_data_auto_refresh.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/motion/fade_through_page.dart';

class PageVisibilityProvider extends InheritedNotifier<ValueNotifier<int>> {
  const PageVisibilityProvider({
    required ValueNotifier<int> currentPage,
    required this.pageFloat,
    required super.child,
    super.key,
  }) : super(notifier: currentPage);

  final ValueNotifier<double> pageFloat;

  static int? of(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PageVisibilityProvider>()
        ?.notifier
        ?.value;
  }

  static ValueNotifier<double>? pageFloatOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<PageVisibilityProvider>()
        ?.pageFloat;
  }
}

class _MainNavigationScaffold extends ConsumerStatefulWidget {
  final String currentLocation;
  final Widget child;

  const _MainNavigationScaffold({
    required this.currentLocation,
    required this.child,
  });

  @override
  ConsumerState<_MainNavigationScaffold> createState() =>
      _MainNavigationScaffoldState();
}

class _MainNavigationScaffoldState
    extends ConsumerState<_MainNavigationScaffold> {
  late final PageController _pageController;
  late final ValueNotifier<int> _currentPageNotifier;
  late final ValueNotifier<double> _pageFloatNotifier;
  bool _isPageChanging = false;

  @override
  void initState() {
    super.initState();
    final initialPage = _getIndexFromLocation(widget.currentLocation);
    _pageController = PageController(initialPage: initialPage);
    _currentPageNotifier = ValueNotifier<int>(initialPage);
    _pageFloatNotifier = ValueNotifier<double>(initialPage.toDouble());
    _pageController.addListener(_onPageScroll);
  }

  void _onPageScroll() {
    if (_pageController.position.isScrollingNotifier.value) {
      FocusManager.instance.primaryFocus?.unfocus();
    }

    if (_pageController.hasClients && _pageController.page != null) {
      final page = _pageController.page!;
      if (_pageFloatNotifier.value != page) {
        _pageFloatNotifier.value = page;
      }
      final currentPage = page.round();
      if (_currentPageNotifier.value != currentPage &&
          (page - currentPage).abs() < 0.1) {
        _currentPageNotifier.value = currentPage;
      }
    }
  }

  @override
  void dispose() {
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _currentPageNotifier.dispose();
    _pageFloatNotifier.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_MainNavigationScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentLocation != widget.currentLocation &&
        !_isPageChanging) {
      final newIndex = _getIndexFromLocation(widget.currentLocation);
      if (_pageController.hasClients &&
          _pageController.page?.round() != newIndex) {
        _pageController.jumpToPage(newIndex);
      }
    }
  }

  void _onPageChanged(int index) {
    if (_isPageChanging) return;

    _isPageChanging = true;
    final routes = ['/home', '/asset', '/pix', '/swap', '/menu'];
    if (index >= 0 && index < routes.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.go(routes[index]);
          _isPageChanging = false;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = _getIndexFromLocation(widget.currentLocation);

    return PageVisibilityProvider(
      currentPage: _currentPageNotifier,
      pageFloat: _pageFloatNotifier,
      child: PlatformSafeArea(
        child: Scaffold(
          body: PageView(
            controller: _pageController,
            onPageChanged: _onPageChanged,
            // The pager stops at the first and the last tab. iOS would
            // bounce past them and show the black behind the tabs. Android
            // clamps already and keeps its stretch at the ends. The page
            // snap still applies on top.
            physics: const ClampingScrollPhysics(),
            children: [
              const HomeScreen(),
              const HoldingsAsseetScreen(),
              // Where Pix is closed, the tab tells why instead.
              const PixGate(child: PixHubScreen()),
              const SwapScreen(),
              const MainSettingsScreen(),
            ],
          ),
          extendBody: true,
          resizeToAvoidBottomInset: false,
          bottomNavigationBar: CustomBottomNavBar(
            currentIndex: currentIndex,
            // The lens of the bar follows the finger during a swipe.
            pagePosition: _pageFloatNotifier,
            onTap: (index) {
              if (_pageController.hasClients) {
                _pageController.jumpToPage(index);
              }
            },
          ),
        ),
      ),
    );
  }
}

/// Developer tools (`/dev/*`) are registered only in debug builds.
const bool kDevRoutesEnabled = kDebugMode;

final walletRoutes = buildWalletRoutes();

List<RouteBase> buildWalletRoutes({
  bool devRoutesEnabled = kDevRoutesEnabled,
}) => [
  if (devRoutesEnabled) ..._devRoutes(),
  // Live detail surface for an in-progress peg-in / peg-out. Reads
  // the optimistic row from `pendingSwapsProvider` by localId so the
  // screen updates as the phase machine advances; gracefully shows a
  // "completed" view when the reconciler retires the row mid-view.
  GoRoute(
    path: '/swap/converting/:localId',
    builder: (context, state) {
      final localId = state.pathParameters['localId']!;
      return ConvertingDetailsScreen(localId: localId);
    },
  ),
  GoRoute(
    path: '/send-asset',
    builder: (context, state) => const NewTransactionScreen(),
  ),
  GoRoute(
    path: '/send-funds/review-simple',
    builder: (context, state) => const ReviewTransactionScreen(),
  ),
  GoRoute(
    path: '/send-funds/review-onchain',
    builder: (context, state) => const ReviewOnchainTransactionScreen(),
  ),
  GoRoute(
    path: '/send-funds/scanner',
    builder: (context, state) => const QRCodeScannerScreen(),
  ),
  GoRoute(
    path: '/receive-asset',
    builder: (context, state) => const ReceiveFundsScreen(),
  ),
  GoRoute(
    path: '/receive-qr',
    builder: (context, state) {
      final extra = state.extra as Map<String, dynamic>;
      return ReceiveQRScreen(
        qrData: extra['qrData'] as String,
        displayAddress: extra['displayAddress'] as String,
        asset: extra['asset'] as Asset,
        network: extra['network'] as NetworkType,
        amount: extra['amount'] as double?,
        description: extra['description'] as String?,
      );
    },
  ),
  // The tabs open from a screen that replaces the whole stack: the PIN on
  // launch, the opening of an imported wallet, the end of a flow. They fade
  // in over it instead of sliding in from the side. A page opened over the
  // tabs keeps the transition of the platform, and the tabs move under it
  // as any page does.
  ShellRoute(
    pageBuilder: (context, state, child) => fadeThroughPage(
      context: context,
      state: state,
      child: UserDataAutoRefresh(
        child: _MainNavigationScaffold(
          currentLocation: state.uri.toString(),
          child: child,
        ),
      ),
    ),
    routes: [
      GoRoute(
        path: '/home',
        pageBuilder: (context, state) =>
            NoTransitionPage(child: const HomeScreen()),
      ),
      GoRoute(
        path: '/asset',
        pageBuilder: (context, state) =>
            NoTransitionPage(child: HoldingsAsseetScreen()),
      ),
      GoRoute(
        path: '/pix',
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: PixGate(child: PixHubScreen())),
      ),
      GoRoute(
        path: '/swap',
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: SwapScreen()),
      ),
      GoRoute(
        path: '/menu',
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: MainSettingsScreen()),
      ),
    ],
  ),
];

int _getIndexFromLocation(String location) {
  if (location.startsWith('/home')) return 0;
  if (location.startsWith('/asset')) return 1;
  if (location.startsWith('/pix')) return 2;
  if (location.startsWith('/swap')) return 3;
  if (location.startsWith('/menu')) return 4;
  return 0;
}

/// The swap simulator can wipe pending swap state, so these routes must never
/// exist in a release build. `kDebugMode` is a compile-time constant: in
/// release this returns an empty list and the screens are tree-shaken away.
List<RouteBase> _devRoutes() {
  if (!kDebugMode) return const [];
  return [
    GoRoute(
      path: '/dev/swap-simulator',
      builder: (context, state) => const SwapSimulatorScreen(),
    ),
    GoRoute(
      path: '/dev/raw-tx-dump',
      builder: (context, state) => const RawTxDumpScreen(),
    ),
  ];
}
