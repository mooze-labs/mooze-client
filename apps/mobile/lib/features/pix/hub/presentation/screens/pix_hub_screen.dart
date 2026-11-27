import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal_record.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_hub_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_send_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/deposit/pix_deposit_entry.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_formatters.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_header.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_tour.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_operation_list.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_primary_action_cards.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_section_header.dart';
import 'package:mooze_mobile/features/pix/shared/di/providers/pix_onboarding_service_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/first_time_pix_sheet.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_limits_info_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/features/wallet/routes.dart'
    show PageVisibilityProvider;
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/shared/widgets/motion/staggered_entrance.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Entry point of every Pix operation.
///
/// The screen keeps the identity of the home screen — same logo, same spacing
/// grid — and splits the area in three blocks: the title, the primary
/// shortcuts and the lists of operations and preferences.
///
/// The layout uses a 4 pt spacing scale. Tight text pairs use 2 pt half steps.
///
/// The five blocks enter with a staggered fade and rise, once per app
/// session (see [StaggeredEntrance]). A tab return shows them at once.
///
/// On the first visit, after the first-access notices, a guided tour walks
/// the hub (see [PixHubTour]); "How it works" in the info sheet shows it
/// again.
class PixHubScreen extends ConsumerStatefulWidget {
  const PixHubScreen({super.key});

  @override
  ConsumerState<PixHubScreen> createState() => _PixHubScreenState();
}

class _PixHubScreenState extends ConsumerState<PixHubScreen> {
  /// Distance that already counts as "scrolled away from the top".
  static const double _scrollThreshold = 4;

  /// Below this width the page gutter drops from 20 to 16.
  static const double _compactWidth = 360;

  final ScrollController _scrollController = ScrollController();

  /// Drives the header background: transparent at the top, page color below.
  bool _isScrolled = false;

  /// The guided tour of the hub, and the one on screen, if any.
  final _tour = PixHubTour();
  GuidedTour? _tourShown;

  /// Set from the moment the tour is asked for until it ends.
  bool _touring = false;

  /// Whether the first-access notices are behind the user: the terms were
  /// accepted, now or before, and the limits notice closed. The tour waits
  /// for them.
  bool _noticesDone = false;

  /// Where the main pager stands, or null outside it.
  ValueNotifier<double>? _pageFloat;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkFirstAccess());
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
    // A page pushed over the tabs hides the hub, not the tour, which sits
    // above the whole app: it goes.
    if (!(ModalRoute.isCurrentOf(context) ?? true)) _dismissTour();
  }

  @override
  void dispose() {
    _pageFloat?.removeListener(_onPageFloat);
    // The pager keeps no tab alive: leaving the hub disposes it, and its
    // tour closes unseen, to show on the next visit.
    _dismissTour();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    final isScrolled = _scrollController.offset > _scrollThreshold;
    if (isScrolled != _isScrolled) {
      setState(() => _isScrolled = isScrolled);
    }
  }

  /// Shows the terms and the limits notices the first time the user opens Pix.
  ///
  /// The hub keeps this behaviour from the previous Pix screen so the existing
  /// onboarding is not lost.
  ///
  /// Then, on the first visit, the guided tour, once the last notice is
  /// gone. Terms not accepted: no tour, as no Pix.
  Future<void> _checkFirstAccess() async {
    final onboarding = ref.read(pixOnboardingServiceProvider);
    if (await onboarding.hasSeenFirstTimeDialog()) {
      if (!mounted) return;
      _noticesDone = true;
      _startTourOnFirstVisit();
      return;
    }
    if (!mounted) return;

    final accepted = await FirstTimePixSheet.show(context);
    if (accepted != true || !mounted) return;

    await onboarding.markFirstTimeDialogAsSeen();
    if (!mounted) return;
    await PixLimitsInfoSheet.show(context);
    if (!mounted) return;
    _noticesDone = true;
    _startTourAfterSheet(() => _startTourOnFirstVisit());
  }

  bool _settled(double page) => (page - _pixPageIndex).abs() < 0.001;

  /// The tour points at the widgets of the tab: it starts once the tab
  /// stands still. It goes away with the tab, which the pager disposes.
  void _onPageFloat() {
    final page = _pageFloat?.value;
    if (page == null || !mounted) return;
    if (_settled(page)) _startTourOnFirstVisit();
  }

  /// Shows the guided tour on the first visit, once the notices are behind
  /// the user and the tab stands still with nothing over it. Only in the
  /// main pager: a screen without it never knows that the tab stands
  /// still.
  void _startTourOnFirstVisit() {
    if (_touring || !_noticesDone) return;
    final page = _pageFloat?.value;
    if (page == null || !_settled(page)) return;
    if (ref.read(guidedTourSeenProvider(PixHubTour.id))) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _touring) return;
      final page = _pageFloat?.value;
      if (page == null || !_settled(page)) return;
      if (ref.read(guidedTourSeenProvider(PixHubTour.id))) return;
      // A sheet or a dialog on top: not now, the next visit.
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
      _showTour();
    });
    // The tab may come to rest with nothing left to draw: without a frame,
    // the callback above would wait.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Runs [start] once a sheet that just closed has left the screen: the
  /// tour does not come in over it.
  void _startTourAfterSheet(VoidCallback start) {
    unawaited(
      Future<void>.delayed(Motion.of(context, Motion.durationExit), () {
        if (mounted) start();
      }),
    );
  }

  /// Shows the guided tour, and marks it seen when the user ends it, by its
  /// last step or by "Skip".
  void _showTour() {
    _tourShown?.dismiss();
    _tourShown = null;
    _touring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_touring || _tourShown != null) return;
      _tourShown = GuidedTour.show(
        context,
        steps: _tour.steps(AppLocalizations.of(context)),
        onEnd: (_) {
          _tourShown = null;
          _touring = false;
          if (!mounted) return;
          unawaited(
            ref.read(guidedTourSeenProvider(PixHubTour.id).notifier).markSeen(),
          );
        },
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Shows the tour again, from the info sheet, once the sheet is gone and
  /// if the hub is still on top.
  void _showTourAgain() => _startTourAfterSheet(() {
    if (ModalRoute.isCurrentOf(context) ?? true) _showTour();
  });

  /// Closes the tour unseen: the user did not end it.
  void _dismissTour() {
    _tourShown?.dismiss();
    _tourShown = null;
    _touring = false;
  }

  void _openDeposit() => openOwnPixDeposit(context, ref);

  void _startSend(String route) {
    ref.read(pixSendControllerProvider.notifier).reset();
    context.push(route);
  }

  /// Guidance about how Pix works, including the deposit notice.
  ///
  /// It opens in the floating glass sheet of the other info buttons.
  void _showPixInfo() {
    final t = AppLocalizations.of(context);
    showGlassInfoSheet(
      context,
      title: t.pix_hub_info_title,
      steps: [
        (t.pix_hub_info_send_title, t.pix_hub_info_send_body),
        (t.pix_hub_info_deposit_title, t.pix_hub_info_deposit_body),
        (t.pix_hub_deposit_notice_title, t.pix_hub_deposit_notice_body),
      ],
      actionLabel: t.pix_hub_deposit_notice_screen_title,
      onAction: () => context.push('/pix/deposit/notice'),
      secondaryActionLabel: t.pix_hub_menu_fees,
      onSecondaryAction: () => context.push('/pix/fees'),
      tertiaryActionLabel: t.guided_tour_show_again,
      onTertiaryAction: _showTourAgain,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    // The shell scaffold draws the body under the navigation bar and reports
    // the bar height as bottom padding. The list ends above the bar.
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // On a tablet the content keeps a readable width and stays centered; a
    // wide one splits it into two columns. A phone keeps its margin.
    final width = MediaQuery.sizeOf(context).width;
    final twoColumns = AdaptiveLayout.twoColumns(context);
    final gutter = AdaptiveLayout.gutterFor(
      width,
      maxWidth: twoColumns
          ? AdaptiveLayout.twoColumnWidth
          : AdaptiveLayout.singleColumnWidth,
      gutter: width < _compactWidth ? 16.0 : 20.0,
    );
    final actions = [
      _PrimaryActions(onDeposit: _openDeposit, onSend: _startSend, tour: _tour),
      _PendingWithdrawals(listKey: _tour.pending),
    ];
    Widget operations({double top = _sectionGap}) => _HubSection(
      title: t.pix_hub_other_operations,
      top: top,
      child: KeyedSubtree(
        key: _tour.operations,
        child: _OtherOperations(onSend: _startSend),
      ),
    );
    final preferences = _HubSection(
      title: t.pix_hub_preferences,
      child: KeyedSubtree(key: _tour.preferences, child: const _Preferences()),
    );

    // The safe area starts below the status bar. The header paints the
    // backdrop slice that starts there.
    final topInset = MediaQuery.paddingOf(context).top;

    return Scaffold(
      body: Stack(
        children: [
          // The shared backdrop of the main screens, behind the status bar.
          const Positioned.fill(child: AppBackdrop()),
          PlatformSafeArea(
            iosTop: true,
            androidTop: true,
            androidBottom: false,
            // The header is pinned on top of the list, so the content
            // scrolls under it instead of pushing it away.
            child: Stack(
              children: [
                RefreshIndicator(
                  onRefresh: () async {
                    refreshPixHub(ref);
                    ref.invalidate(pixPendingWithdrawalSyncProvider);
                  },
                  displacement: PixHubHeader.height + 16,
                  child: ListView(
                    controller: _scrollController,
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      PixHubHeader.height + 4,
                      gutter,
                      bottomInset + 24,
                    ),
                    children: [
                      StaggeredEntrance(
                        sessionKey: PixHubScreen,
                        // The list stretches its children. The entrance
                        // keeps that layout.
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        sections: [
                          const _HubTitle(),
                          if (twoColumns)
                            // A wide tablet: the main actions on the left,
                            // the other ways to pay and the settings beside
                            // them, from the same height.
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: actions,
                                  ),
                                ),
                                const SizedBox(width: AdaptiveLayout.columnGap),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [operations(top: 0), preferences],
                                  ),
                                ),
                              ],
                            )
                          else ...[
                            ...actions,
                            operations(),
                            preferences,
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: PixHubHeader(
                    onScan: () => _startSend('/pix/send/scan'),
                    onInfo: _showPixInfo,
                    isScrolled: _isScrolled,
                    horizontalPadding: gutter,
                    backdropOrigin: topInset,
                    scanKey: _tour.scan,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The place of the Pix tab in the main pager.
const int _pixPageIndex = 2;

/// Space above each section below the primary actions.
const double _sectionGap = 32;

/// Space between a section title and its content.
const double _sectionTitleGap = 8;

/// The screen name and the line that explains the area.
///
/// The title is larger than the title of the inner Pix screens, because the
/// hub is the root of a tab.
class _HubTitle extends StatelessWidget {
  const _HubTitle();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(
              t.pix_hub_title,
              style: context.textTheme.headlineMedium?.copyWith(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                height: 1.15,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            t.pix_hub_subtitle,
            style: context.textTheme.bodyMedium?.copyWith(
              color: context.colors.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// A titled section of the hub: the gap above, the title, and the content.
///
/// All sections use the same gaps, so the page keeps one rhythm.
class _HubSection extends StatelessWidget {
  final String title;
  final Widget child;

  /// Space above the section: none at the top of a column.
  final double top;

  const _HubSection({
    required this.title,
    required this.child,
    this.top = _sectionGap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PixSectionHeader(title: title),
          const SizedBox(height: _sectionTitleGap),
          child,
        ],
      ),
    );
  }
}

/// Receive as a full-width card, with send and deposit below it.
class _PrimaryActions extends StatelessWidget {
  final VoidCallback onDeposit;
  final void Function(String route) onSend;

  /// Puts its keys on the three cards.
  final PixHubTour tour;

  const _PrimaryActions({
    required this.onDeposit,
    required this.onSend,
    required this.tour,
  });

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    return Column(
      children: [
        KeyedSubtree(
          key: tour.receive,
          child: PixHighlightActionCard(
            icon: PixIcons.qrCode,
            label: t.pix_hub_shortcut_receive,
            description: t.pix_hub_shortcut_receive_description,
            onTap: () => context.push('/pix/receive'),
          ),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: KeyedSubtree(
                  key: tour.send,
                  child: PixCompactActionCard(
                    icon: PixIcons.send,
                    label: t.pix_hub_shortcut_send,
                    onTap: () => onSend('/pix/send'),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: KeyedSubtree(
                  key: tour.deposit,
                  child: PixCompactActionCard(
                    icon: PixIcons.deposit,
                    label: t.pix_hub_shortcut_deposit,
                    onTap: onDeposit,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Withdrawals whose DePix may have left the wallet without a final status.
///
/// The list comes from the local records, so a payment interrupted by a
/// restart stays visible. The hub reads their backend status when it opens
/// and on each refresh. A tap opens the result screen, which polls the
/// status again.
///
/// The section grows and fades in when the first record appears, and
/// shrinks and fades out when the last one goes, over
/// [Motion.durationEmphasis]. With reduced motion, it changes at once.
class _PendingWithdrawals extends ConsumerWidget {
  /// Goes on the list of the sends: a guided tour points at it.
  final GlobalKey? listKey;

  const _PendingWithdrawals({this.listKey});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(pixPendingWithdrawalsProvider);
    final content = records.isEmpty
        ? const SizedBox(key: ValueKey('none'), width: double.infinity)
        : _PendingWithdrawalList(
            key: const ValueKey('list'),
            records: records,
            listKey: listKey,
          );

    return SizeFadeSwitcher(child: content);
  }
}

class _PendingWithdrawalList extends ConsumerWidget {
  final List<PixWithdrawalRecord> records;
  final GlobalKey? listKey;

  const _PendingWithdrawalList({
    super.key,
    required this.records,
    this.listKey,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: _sectionGap),
        PixSectionHeader(title: t.pix_hub_pending_withdrawals_title),
        const SizedBox(height: _sectionTitleGap),
        PixOperationList(
          key: listKey,
          items: [
            for (final record in records)
              PixOperationItem(
                // The hourglass marks a payment without a final status.
                icon: PixIcons.pending,
                label: t.pix_hub_pending_withdrawal_item(
                  formatBrlCents(record.payoutAmountInCents),
                  record.maskedKey,
                ),
                onTap: () {
                  ref.read(pixSendControllerProvider.notifier).resume(record);
                  context.push('/pix/send/result');
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          t.pix_hub_pending_withdrawal_hint,
          // Secondary, not tertiary: the tertiary gray fails 4.5:1 on the
          // light page background.
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// The five Pix operations reachable from the hub.
class _OtherOperations extends StatelessWidget {
  final void Function(String route) onSend;

  const _OtherOperations({required this.onSend});

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    return PixOperationList(
      items: [
        PixOperationItem(
          icon: PixIcons.key,
          label: t.pix_hub_action_pay_key,
          onTap: () => onSend('/pix/send/key'),
        ),
        PixOperationItem(
          icon: PixIcons.scan,
          label: t.pix_hub_action_pay_qr,
          onTap: () => onSend('/pix/send/scan'),
        ),
        PixOperationItem(
          icon: PixIcons.copy,
          label: t.pix_hub_action_copy_paste,
          onTap: () => onSend('/pix/send/code'),
        ),
        PixOperationItem(
          icon: PixIcons.link,
          label: t.pix_hub_action_links,
          onTap: () => context.push('/pix/links'),
        ),
        PixOperationItem(
          icon: PixIcons.history,
          label: t.pix_hub_action_history,
          onTap: () => context.push('/pix/history'),
        ),
      ],
    );
  }
}

/// Limits and level, both served by the screens that already exist.
class _Preferences extends StatelessWidget {
  const _Preferences();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    return PixOperationList(
      items: [
        PixOperationItem(
          icon: PixIcons.shieldCheck,
          label: t.pix_hub_preferences_limits,
          onTap: () => context.push('/pix/limits'),
        ),
        PixOperationItem(
          icon: PixIcons.star,
          label: t.pix_hub_preferences_level,
          onTap: () => context.push('/wallet-levels'),
        ),
      ],
    );
  }
}
