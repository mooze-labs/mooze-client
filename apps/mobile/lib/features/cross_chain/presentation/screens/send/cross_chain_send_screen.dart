import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_progress.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../routes.dart';
import '../../cross_chain_error_text.dart';
import '../../controllers/send/cross_chain_send_controller.dart';
import '../../providers/send/cross_chain_send_providers.dart';
import '../../widgets/cross_chain_network_grid.dart';
import '../../widgets/cross_chain_powered_by.dart';
import '../../widgets/entry/cross_chain_entry_sheet.dart';
import '../../widgets/send/cross_chain_address_input.dart';
import '../../widgets/send/cross_chain_amount_input.dart';
import '../../widgets/send/cross_chain_coin_picker.dart';
import '../../widgets/send/cross_chain_send_format.dart';

/// First step of a send to another network: the coin that arrives (USDT,
/// or USDC converted from USDT), the destination network, the address and
/// the amount. The wallet always pays USDT on Liquid.
///
/// The screen waits for the offered networks. Where the feature is off it
/// says so and points to the Liquid send.
class CrossChainSendScreen extends ConsumerWidget {
  const CrossChainSendScreen({super.key, this.entryAddress});

  /// An address of another network given on the wallet's send. The steps
  /// then offer only the coins and networks it works on, and the address
  /// step starts with it.
  final String? entryAddress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final networks = ref.watch(crossChainNetworksProvider);
    return networks.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => const SendStatusScaffold(
        status: CircularProgressIndicator.adaptive(),
      ),
      error: (_, _) => const _Unavailable(),
      data: (list) => list.isEmpty
          ? const _Unavailable()
          : _SendForm(
              key: const ValueKey('cross_chain_send_form'),
              entryAddress: entryAddress,
            ),
    );
  }
}

/// The feature is off here: a test network, a backend without SideShift or
/// a refused location.
class _Unavailable extends StatelessWidget {
  const _Unavailable();

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.info,
        title: t.cross_chain_send_unavailable_title,
        message: t.cross_chain_send_unavailable_body,
      ),
      bottomAction: PrimaryButton(
        text: t.cross_chain_common_entry_send_liquid,
        onPressed: () => context.pushReplacement(liquidSendPath),
      ),
    );
  }
}

/// The steps of the send, in order.
enum _SendStep { coin, network, address, amount }

class _SendForm extends ConsumerStatefulWidget {
  const _SendForm({super.key, this.entryAddress});

  final String? entryAddress;

  @override
  ConsumerState<_SendForm> createState() => _SendFormState();
}

/// The send split in four steps, one choice each, like the receive and the
/// check of the recovery phrase: the coin that arrives, the network, the
/// address (with the memo where the network needs one) and the amount. The
/// last step opens the review, which holds the quote and the slide.
class _SendFormState extends ConsumerState<_SendForm> {
  final TextEditingController _memo = TextEditingController();
  _SendStep _step = _SendStep.coin;

  /// The routes the address of the wallet's send works on, or null when
  /// the send started here.
  List<CrossChainNetworkInfo>? _entryRoutes;

  @override
  void initState() {
    super.initState();
    _memo.text = ref.read(crossChainSendControllerProvider).memo;
    final address = widget.entryAddress;
    if (address != null) {
      final rules = ref.read(crossChainAddressRulesProvider);
      final routes = [
        for (final route in ref.read(crossChainSendControllerProvider).networks)
          if (rules.check(route.network, address) == null) route,
      ];
      if (routes.isNotEmpty) {
        _entryRoutes = routes;
        // The flow cannot change while the tree builds.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ref
              .read(crossChainSendControllerProvider.notifier)
              .setAddress(address);
        });
      }
    }
  }

  /// The routes of [coin] the step of the network offers: those the
  /// given address works on, or all.
  List<CrossChainNetworkInfo> _routesOf(
    CrossChainSendState state,
    CrossChainCoin? coin,
  ) {
    final entry = _entryRoutes;
    if (entry == null) return state.coinNetworks;
    return [
      for (final route in entry)
        if (route.coin == coin) route,
    ];
  }

  /// Chooses [coin] and, when the given address works on a single network
  /// of it, that network too.
  void _chooseCoin(CrossChainCoin coin) {
    final notifier = ref.read(crossChainSendControllerProvider.notifier);
    if (ref.read(crossChainSendControllerProvider).coin != coin) {
      notifier.selectCoin(coin);
    }
    final state = ref.read(crossChainSendControllerProvider);
    final routes = _routesOf(state, coin);
    if (_entryRoutes != null &&
        routes.length == 1 &&
        state.network?.network != routes.single.network) {
      notifier.selectNetwork(routes.single.network);
    }
  }

  @override
  void dispose() {
    _memo.dispose();
    super.dispose();
  }

  /// One step back, or out of the flow from the first step.
  void _back() {
    if (ref.read(crossChainSendControllerProvider).isBusy) return;
    if (_step == _SendStep.coin) {
      Navigator.of(context).maybePop();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _step = _SendStep.values[_step.index - 1]);
  }

  void _next() {
    FocusScope.of(context).unfocus();
    setState(() => _step = _SendStep.values[_step.index + 1]);
  }

  Future<void> _review() async {
    FocusScope.of(context).unfocus();
    final ready = await ref
        .read(crossChainSendControllerProvider.notifier)
        .requestQuote();
    if (!mounted) return;
    if (ready) {
      await context.push(CrossChainPaths.sendReview);
      return;
    }
    final failure = ref.read(crossChainSendControllerProvider).failure;
    if (failure != null) {
      AppSnackBar.error(
        context,
        crossChainErrorText(AppLocalizations.of(context), failure),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(crossChainSendControllerProvider);
    final notifier = ref.read(crossChainSendControllerProvider.notifier);
    final network = state.network;
    final entryRoutes = _entryRoutes;
    // With an address given, only the coins that can arrive on it.
    final coins = entryRoutes == null
        ? state.coins
        : CrossChainSendState.coinsOf(entryRoutes);
    // With one coin there is nothing to choose: it is the coin.
    final chosen = state.coin;
    final coin = chosen != null && coins.contains(chosen)
        ? chosen
        : (coins.length == 1 ? coins.single : null);
    final routes = _routesOf(state, coin);
    // A new network starts without a memo: the field follows the flow.
    ref.listen(crossChainSendControllerProvider.select((s) => s.memo), (
      _,
      memo,
    ) {
      if (_memo.text != memo) _memo.text = memo;
    });
    final switchDuration = Motion.of(context, Motion.durationBase);
    final networkName = network?.displayName ?? '';
    final ticker = coin?.ticker ?? '';

    final (title, highlight, subtitle) = switch (_step) {
      _SendStep.coin => (
        t.cross_chain_send_step_coin_title,
        t.cross_chain_send_step_coin_highlight,
        t.cross_chain_send_step_coin_subtitle,
      ),
      _SendStep.network => (
        t.cross_chain_send_step_network_title,
        t.cross_chain_send_step_network_highlight(ticker),
        t.cross_chain_send_step_network_subtitle,
      ),
      _SendStep.address => (
        t.cross_chain_send_step_address_title,
        t.cross_chain_send_step_address_highlight,
        t.cross_chain_send_step_address_subtitle(ticker, networkName),
      ),
      _SendStep.amount => (
        t.cross_chain_send_step_amount_title,
        t.cross_chain_send_step_amount_highlight,
        t.cross_chain_send_step_amount_subtitle,
      ),
    };

    final Widget action = switch (_step) {
      _SendStep.coin => PrimaryButton(
        key: const ValueKey('cross_chain_send_next'),
        text: t.cross_chain_receive_continue,
        isEnabled: coin != null,
        onPressed: coin == null
            ? null
            : () {
                _chooseCoin(coin);
                _next();
              },
      ),
      _SendStep.network => PrimaryButton(
        key: const ValueKey('cross_chain_send_next'),
        text: t.cross_chain_receive_continue,
        isEnabled: network != null,
        onPressed: network == null ? null : _next,
      ),
      _SendStep.address => PrimaryButton(
        key: const ValueKey('cross_chain_send_next'),
        text: t.cross_chain_receive_continue,
        isEnabled:
            network != null &&
            state.addressStatus == CrossChainAddressStatus.valid,
        onPressed:
            network != null &&
                state.addressStatus == CrossChainAddressStatus.valid
            ? _next
            : null,
      ),
      _SendStep.amount => PrimaryButton(
        key: const ValueKey('cross_chain_send_continue'),
        text: t.cross_chain_send_continue,
        isEnabled: state.canQuote,
        isLoading: state.isBusy,
        onPressed: state.canQuote ? _review : null,
      ),
    };

    final List<Widget> content = switch (_step) {
      _SendStep.coin => [
        if (entryRoutes != null) ...[
          SendNotice(
            key: const ValueKey('cross_chain_send_detected'),
            icon: PixIcons.exchange,
            message: t.cross_chain_send_detected(
              networkNamesText(t, entryRoutes),
            ),
          ),
          const SizedBox(height: 20),
        ],
        CrossChainCoinPicker(
          coins: coins,
          selected: coin,
          enabled: !state.isBusy,
          onSelected: notifier.selectCoin,
        ),
      ],
      _SendStep.network => [
        CrossChainNetworkGrid(
          routes: routes,
          selected: network,
          enabled: !state.isBusy,
          onSelected: (info) => notifier.selectNetwork(info.network),
          keyOf: (info) => ValueKey('cross_chain_network_${info.network.name}'),
        ),
        if (coin != null) ...[
          const SizedBox(height: 16),
          _RouteNote(coin: coin, network: network),
        ],
      ],
      _SendStep.address => [
        const CrossChainAddressInput(),
        if (network != null && network.needsMemo) ...[
          const SizedBox(height: 20),
          SendSectionLabel(t.cross_chain_send_memo_label),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('cross_chain_memo_field'),
            controller: _memo,
            enabled: !state.isBusy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: t.cross_chain_send_memo_hint),
            onChanged: notifier.setMemo,
          ),
          const SizedBox(height: 8),
          _Hint(t.cross_chain_send_memo_help),
        ],
      ],
      _SendStep.amount => [
        const CrossChainAmountInput(),
        const SizedBox(height: 32),
        const CrossChainPoweredBy(),
      ],
    };

    return PopScope(
      canPop: _step == _SendStep.coin && !state.isBusy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: BackdropPageScaffold(
        title: t.cross_chain_send_title,
        leading: BackButton(onPressed: _back),
        bottomAction: action,
        body: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            BackdropPageScaffold.gutter,
            8,
            BackdropPageScaffold.gutter,
            16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // An earlier transfer of unknown outcome blocks a new one.
              const PendingOperationBanner(
                wallet: ChainId.liquid,
                kind: SpendKind.crossChain,
              ),
              SeedCheckProgress(
                step: _step.index,
                total: _SendStep.values.length,
              ),
              const SizedBox(height: 20),
              // The next step comes in from the side, as in the receive.
              AnimatedSwitcher(
                duration: switchDuration,
                switchInCurve: Motion.curveEnter,
                switchOutCurve: Motion.curveExit,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topLeft,
                  children: [...previous, if (current != null) current],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0.08, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey(_step),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TitleAndSubtitleCreateWallet(
                        title: title,
                        highlighted: highlight,
                        subtitle: subtitle,
                      ),
                      const SizedBox(height: 20),
                      ...content,
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet line under a section label.
class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: context.textTheme.bodySmall?.copyWith(
        color: context.colors.textSecondary,
      ),
    );
  }
}

/// What leaves the wallet and what arrives: USDT from Liquid, and [coin]
/// on [network]. For USDC it says the coin changes on the way.
class _RouteNote extends StatelessWidget {
  const _RouteNote({required this.coin, required this.network});

  final CrossChainCoin coin;
  final CrossChainNetworkInfo? network;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final network = this.network;
    final color = context.colors.textSecondary;
    return Row(
      key: const ValueKey('cross_chain_route_note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: PixIcon(PixIcons.exchange, size: 16, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            network == null
                ? t.cross_chain_send_route_note_any(coin.ticker)
                : t.cross_chain_send_route_note(
                    coin.ticker,
                    network.displayName,
                  ),
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
