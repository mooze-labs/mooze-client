import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_underline_field.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_progress.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/clipboard/clipboard_reader.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/motion/skeleton.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../di/cross_chain_providers.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/receive/cross_chain_receive_controller.dart';
import '../../widgets/receive/cross_chain_coin_option.dart';
import '../../widgets/receive/cross_chain_deposit_instructions.dart';
import '../../widgets/cross_chain_network_grid.dart';
import '../../widgets/cross_chain_conversion_scene.dart';
import '../../widgets/transfer/cross_chain_transfer_labels.dart';

/// Receive USDT or USDC from another network into the wallet, where it
/// arrives as USDT on Liquid.
///
/// Three steps, one choice each, like the check of the recovery phrase:
/// the coin, the network it comes from, then an optional address of the
/// user's on that network for a refund, with the button that makes the
/// deposit address. While SideShift makes it, the swap scene of the app
/// plays: the coin of the other network trades places with the wallet's
/// USDT. Then the screen shows where to send the coin (QR code, memo when
/// the network needs one, limits, time left, warning). Every address is a
/// new transfer: one is never reused.
///
/// No amount is asked: the transfer takes any amount between the limits
/// of the pair, which the deposit screen shows.
class CrossChainReceiveScreen extends ConsumerStatefulWidget {
  const CrossChainReceiveScreen({
    super.key,
    this.initialCoin,
    this.initialNetwork,
  });

  /// The coin chosen before the screen opened, if any: the flow starts at
  /// the network.
  final CrossChainCoin? initialCoin;

  /// The network chosen before the screen opened, if any: the flow starts
  /// at the refund address.
  final CrossChainNetwork? initialNetwork;

  @override
  ConsumerState<CrossChainReceiveScreen> createState() =>
      _CrossChainReceiveScreenState();
}

/// The steps of the flow, in order.
enum _Step { coin, network, refund }

class _CrossChainReceiveScreenState
    extends ConsumerState<CrossChainReceiveScreen>
    with SingleTickerProviderStateMixin {
  final _refund = TextEditingController();
  // Made in initState, never lazily: a lazy one would first be built in
  // dispose when the user leaves before making an address.
  late final AnimationController _scene;

  late _Step _step = widget.initialCoin == null
      ? _Step.coin
      : widget.initialNetwork == null
      ? _Step.network
      : _Step.refund;

  /// The deposit address is being made, and the scene plays.
  bool _making = false;

  @override
  void initState() {
    super.initState();
    _scene = AnimationController(
      vsync: this,
      duration: Motion.durationConversion,
    );
    final coin = widget.initialCoin;
    if (coin != null) {
      // After the first frame: the controller is auto-disposed and lives
      // with the screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _controller.preselect(coin: coin, network: widget.initialNetwork);
      });
    }
  }

  @override
  void dispose() {
    _scene.dispose();
    _refund.dispose();
    super.dispose();
  }

  CrossChainReceiveController get _controller =>
      ref.read(crossChainReceiveControllerProvider.notifier);

  /// One step back, or out of the flow from the first step.
  void _back() {
    if (_making) return;
    if (_step == _Step.coin) {
      Navigator.of(context).maybePop();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _step = _Step.values[_step.index - 1]);
  }

  void _next() {
    FocusScope.of(context).unfocus();
    setState(() => _step = _Step.values[_step.index + 1]);
  }

  Future<void> _paste() async {
    final text = await ClipboardReader.readText();
    if (!mounted || text == null) return;
    _refund.text = text;
    _controller.refundAddressChanged();
  }

  /// Makes the deposit address while the scene plays. The address shows
  /// once both end; a failure stops the scene and stays on this step.
  Future<void> _generate() async {
    FocusScope.of(context).unfocus();
    final reduced = Motion.isReduced(context);
    setState(() => _making = true);
    if (reduced) {
      _scene.value = 1;
    } else {
      _scene.forward(from: 0);
    }
    await _controller.generate(refundAddress: _refund.text);
    if (!mounted) return;
    if (ref.read(crossChainReceiveControllerProvider).transfer == null) {
      _scene.stop();
      setState(() => _making = false);
      return;
    }
    if (_scene.isAnimating) {
      try {
        await _scene.forward().orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) setState(() => _making = false);
  }

  /// A new address for the same coin and network, from the last step.
  void _startOver() {
    _controller.startOver();
    setState(() => _step = _Step.refund);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(crossChainReceiveControllerProvider);
    final created = state.transfer;
    final Widget page;
    if (created != null && !_making) {
      page = CrossChainDepositInstructions(
        key: ValueKey(created.id),
        created: created,
        onNewAddress: _startOver,
      );
    } else if (_making && state.coin != null && state.network != null) {
      page = _MakingAddress(
        key: const ValueKey('making'),
        coin: state.coin!,
        network: state.network!,
        scene: _scene,
        done: created != null,
      );
    } else {
      page = _steps(context, state);
    }
    return PopScope(
      canPop: !_making && (created != null || _step == _Step.coin),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && created == null) _back();
      },
      child: AnimatedSwitcher(
        duration: Motion.of(context, Motion.durationBase),
        switchInCurve: Motion.curveEnter,
        switchOutCurve: Motion.curveExit,
        child: page,
      ),
    );
  }

  Widget _steps(BuildContext context, CrossChainReceiveState state) {
    final t = AppLocalizations.of(context);
    final networks = ref.watch(crossChainNetworksProvider);
    final offered = networks.valueOrNull ?? const [];
    // The coins with a route, in the order of their first route.
    final coins = {for (final info in offered) info.coin}.toList();
    final coin = coins.contains(state.coin)
        ? state.coin
        : coins.length == 1
        ? coins.single
        : null;
    final routes = [
      for (final info in offered)
        if (info.coin == coin) info,
    ];
    final route = routes
        .where((info) => info.network == state.network)
        .firstOrNull;
    final switchDuration = Motion.of(context, Motion.durationBase);

    final (title, highlight, subtitle) = switch (_step) {
      _Step.coin => (
        t.cross_chain_receive_step_coin_title,
        t.cross_chain_receive_step_coin_highlight,
        t.cross_chain_receive_step_coin_subtitle,
      ),
      _Step.network => (
        t.cross_chain_receive_step_network_title,
        t.cross_chain_receive_step_network_highlight(coin?.ticker ?? ''),
        t.cross_chain_receive_step_network_subtitle,
      ),
      _Step.refund => (
        t.cross_chain_receive_step_refund_title,
        t.cross_chain_receive_step_refund_highlight,
        t.cross_chain_receive_step_refund_subtitle(
          route == null ? '' : crossChainNetworkName(route.network),
        ),
      ),
    };

    final Widget action = switch (_step) {
      _Step.coin => PrimaryButton(
        key: const ValueKey('cross_chain_receive_next'),
        text: t.cross_chain_receive_continue,
        isEnabled: coin != null,
        onPressed: coin == null
            ? null
            : () {
                if (state.coin != coin) _controller.selectCoin(coin);
                _next();
              },
      ),
      _Step.network => PrimaryButton(
        key: const ValueKey('cross_chain_receive_next'),
        text: t.cross_chain_receive_continue,
        isEnabled: route != null,
        onPressed: route == null ? null : _next,
      ),
      _Step.refund => PrimaryButton(
        key: const ValueKey('cross_chain_receive_generate'),
        text: t.cross_chain_receive_generate,
        isLoading: state.generating,
        isEnabled: route != null && !state.generating,
        onPressed: route == null || state.generating ? null : _generate,
      ),
    };

    final Widget content = switch (_step) {
      _Step.coin => networks.when(
        skipLoadingOnRefresh: false,
        loading: () => const _NetworksLoading(),
        error: (_, _) => _NetworksUnavailable(
          onRetry: () => ref.invalidate(crossChainNetworksProvider),
        ),
        data: (list) => list.isEmpty
            ? _NetworksUnavailable(
                onRetry: () => ref.invalidate(crossChainNetworksProvider),
              )
            : _CoinChoice(
                coins: coins,
                offered: list,
                selected: coin,
                onSelected: _controller.selectCoin,
              ),
      ),
      _Step.network => CrossChainNetworkGrid(
        routes: routes,
        selected: route,
        onSelected: _controller.selectNetwork,
        keyOf: (info) => ValueKey(
          'cross_chain_receive_route_${info.coin.name}_${info.network.name}',
        ),
      ),
      _Step.refund => _RefundStep(
        refund: _refund,
        route: route,
        state: state,
        onPaste: _paste,
        onChanged: _controller.refundAddressChanged,
      ),
    };

    return BackdropPageScaffold(
      key: const ValueKey('steps'),
      title: t.cross_chain_receive_title,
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
            SeedCheckProgress(step: _step.index, total: _Step.values.length),
            const SizedBox(height: 20),
            // The next step comes in from the side, as in the check of
            // the recovery phrase.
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
                    content,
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

/// The last step: the optional refund address on the chosen network, and
/// why a deposit address could not be made.
class _RefundStep extends StatelessWidget {
  const _RefundStep({
    required this.refund,
    required this.route,
    required this.state,
    required this.onPaste,
    required this.onChanged,
  });

  final TextEditingController refund;
  final CrossChainNetworkInfo? route;
  final CrossChainReceiveState state;
  final VoidCallback onPaste;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final route = this.route;
    final issue = state.refundIssue;
    final failure = state.failure;
    if (route == null) return const SizedBox.shrink();
    final network = route.network;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SendSectionLabel(t.cross_chain_receive_refund_label),
        PixUnderlineField(
          key: const ValueKey('cross_chain_receive_refund'),
          controller: refund,
          hintText: t.cross_chain_transfer_refund_hint(
            crossChainNetworkName(network),
          ),
          errorText: issue == null
              ? null
              : crossChainRefundIssueText(t, issue, network),
          textInputAction: TextInputAction.done,
          readOnly: state.generating,
          onChanged: (_) => onChanged(),
          suffixIcon: IconButton(
            onPressed: state.generating ? null : onPaste,
            tooltip: t.cross_chain_transfer_paste,
            icon: PixIcon(
              PixIcons.paste,
              size: 18,
              color: context.colors.textSecondary,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          t.cross_chain_receive_refund_help,
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colors.textSecondary,
            height: 1.4,
          ),
        ),
        // SideShift takes no refund memo with a new transfer: on a memo
        // network, only an address of the user's own wallet is safe here.
        // A memo can go with the refund address on the details screen.
        if (route.needsMemo || crossChainNetworkUsesMemo(network)) ...[
          const SizedBox(height: 8),
          Text(
            t.cross_chain_receive_refund_memo_note,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.textSecondary,
              height: 1.4,
            ),
          ),
        ],
        if (failure != null) ...[
          const SizedBox(height: 16),
          SendNotice(
            icon: PixIcons.error,
            tone: PixTone.negative,
            message: crossChainErrorText(t, failure),
          ),
        ],
      ],
    );
  }
}

/// The deposit address being made: the swap scene, and a line that turns
/// to "ready" once SideShift answered.
class _MakingAddress extends StatelessWidget {
  const _MakingAddress({
    super.key,
    required this.coin,
    required this.network,
    required this.scene,
    required this.done,
  });

  final CrossChainCoin coin;
  final CrossChainNetwork network;
  final Animation<double> scene;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return BackdropPageScaffold(
      title: t.cross_chain_receive_title,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: BackdropPageScaffold.gutter,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CrossChainReceiveScene(
                coin: coin,
                network: network,
                animation: scene,
              ),
              const SizedBox(height: 16),
              Semantics(
                liveRegion: true,
                child: Text(
                  done
                      ? t.cross_chain_receive_making_done
                      : t.cross_chain_receive_making,
                  textAlign: TextAlign.center,
                  style: context.textTheme.titleMedium?.copyWith(
                    color: context.colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                t.cross_chain_receive_making_body(
                  coin.ticker,
                  crossChainNetworkName(network),
                ),
                textAlign: TextAlign.center,
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The coins with a route, side by side as a choice of a pair, or one
/// above the other where a large text leaves no room for both.
class _CoinChoice extends StatelessWidget {
  const _CoinChoice({
    required this.coins,
    required this.offered,
    required this.selected,
    required this.onSelected,
  });

  final List<CrossChainCoin> coins;
  final List<CrossChainNetworkInfo> offered;
  final CrossChainCoin? selected;

  /// Null while the choice is locked.
  final ValueChanged<CrossChainCoin>? onSelected;

  /// Width a row of two tiles needs at the normal text size.
  static const double _pairWidth = 300;

  @override
  Widget build(BuildContext context) {
    final select = onSelected;
    Widget option(CrossChainCoin coin) => CrossChainCoinOption(
      key: ValueKey('cross_chain_receive_coin_${coin.name}'),
      coin: coin,
      networkCount: offered.where((n) => n.coin == coin).length,
      selected: coin == selected,
      onTap: select == null ? null : () => select(coin),
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _pairWidth * scale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < coins.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                option(coins[i]),
              ],
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < coins.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: option(coins[i])),
            ],
          ],
        );
      },
    );
  }
}

/// Two tiles in the shape of the network options.
class _NetworksLoading extends StatelessWidget {
  const _NetworksLoading();

  @override
  Widget build(BuildContext context) {
    return const SkeletonShimmer(
      child: Column(
        children: [
          SkeletonBox(width: double.infinity, height: 64, radius: 16),
          SizedBox(height: 8),
          SkeletonBox(width: double.infinity, height: 64, radius: 16),
        ],
      ),
    );
  }
}

/// The feature is off here, or the networks could not be read.
class _NetworksUnavailable extends StatelessWidget {
  const _NetworksUnavailable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendNotice(
      icon: PixIcons.offline,
      message: t.cross_chain_receive_networks_unavailable,
      body: Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: onRetry,
          child: Text(t.cross_chain_receive_retry),
        ),
      ),
    );
  }
}
