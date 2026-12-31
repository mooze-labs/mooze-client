import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/domain/support_case.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart' as core;
import 'package:mooze_mobile/shared/widgets.dart';

import '../providers/swap_execution_provider.dart';
import 'swap_success_screen.dart';

/// Shows the outcome of [execution] on [context]: the success screen, the
/// outcome-unknown screen, or the error.
void showSwapOutcome(BuildContext context, SwapExecution execution) {
  switch (execution.phase) {
    case SwapExecutionPhase.succeeded:
      showSwapSuccess(context, execution.terms, execution.txid ?? '');
    case SwapExecutionPhase.unknown:
      SwapOutcomeUnknownScreen.show(context, terms: execution.terms);
    case SwapExecutionPhase.failed:
      final error = execution.error;
      if (error != null) AppSnackBar.error(context, error.localize(context));
    case SwapExecutionPhase.running || SwapExecutionPhase.slow:
      break;
  }
}

/// The success screen of the swap of [terms], when its amounts are known.
void showSwapSuccess(BuildContext context, SwapTerms terms, String txid) {
  final sent = terms.sendAmount;
  final received = terms.receiveAmount;
  if (sent == null || received == null) return;
  SwapSuccessScreen.show(
    context,
    fromAsset: _asset(terms.sendAssetId, core.Asset.btc),
    toAsset: _asset(terms.receiveAssetId, core.Asset.usdt),
    amountSent: sent / 100000000,
    amountReceived: received / 100000000,
    txid: txid,
  );
}

core.Asset _asset(String? id, core.Asset placeholder) =>
    (id == null ? null : core.Asset.tryFromId(id)) ?? placeholder;

/// Shown when a signed swap may or may not have reached SideSwap.
///
/// It never offers another swap while the outcome is unknown: that could
/// spend the same coins twice. The only action is checking the network.
/// Once the core settles the swap, the screen shows what happened:
///
/// - done: the success screen;
/// - not done: a new swap is safe;
/// - replaced: another transaction spent its coins.
class SwapOutcomeUnknownScreen extends ConsumerStatefulWidget {
  const SwapOutcomeUnknownScreen({super.key, required this.terms});

  final SwapTerms terms;

  static Future<void> show(BuildContext context, {required SwapTerms terms}) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwapOutcomeUnknownScreen(terms: terms),
      ),
    );
  }

  @override
  ConsumerState<SwapOutcomeUnknownScreen> createState() =>
      _SwapOutcomeUnknownScreenState();
}

class _SwapOutcomeUnknownScreenState
    extends ConsumerState<SwapOutcomeUnknownScreen> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    // The record the core just wrote.
    Future.microtask(
      () => ref.read(outgoingOperationsProvider.notifier).reload(),
    );
  }

  /// The latest swap the core has not settled, or the latest swap when all
  /// are settled.
  OutgoingOperation? _swap(List<OutgoingOperation> ops) {
    final swaps = ops.where((o) => o.kind == OperationKind.assetSwap).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (swaps.isEmpty) return null;
    return swaps.firstWhere((o) => o.needsCheck, orElse: () => swaps.first);
  }

  /// The swap as the support of SideSwap needs it.
  SupportCase _supportCase(OutgoingOperation? swap) => SupportCase(
    txid: swap?.txid,
    quoteId: swap?.quoteId ?? '${widget.terms.quoteId}',
    sent: _ticker(widget.terms.sendAssetId),
    received: _ticker(widget.terms.receiveAssetId),
    date: swap?.createdAt,
  );

  String? _ticker(String? assetId) =>
      assetId == null ? null : core.Asset.tryFromId(assetId)?.ticker;

  /// The swap was proven not done: back to the swap screen, which may be
  /// right below this one.
  void _swapAgain() {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go('/swap');
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await ref.read(outgoingOperationsProvider.notifier).checkStatus();
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final ops = ref.watch(outgoingOperationsProvider).valueOrNull ?? const [];
    final swap = _swap(ops);
    final state = swap?.state;

    ref.listen(outgoingOperationsProvider, (previous, next) {
      final before = previous?.valueOrNull == null
          ? null
          : _swap(previous!.valueOrNull!)?.state;
      final now = next.valueOrNull == null ? null : _swap(next.valueOrNull!);
      if (now == null || now.state == before) return;
      if (now.state == OperationState.succeeded ||
          now.state == OperationState.submitted) {
        // The success takes this screen's place: closing it must not come
        // back to a check that is over.
        final navigator = Navigator.of(context);
        navigator.pop();
        showSwapSuccess(navigator.context, widget.terms, now.txid ?? '');
      }
    });

    final (kind, title, message) = switch (state) {
      OperationState.notSent => (
        PixStatusKind.info,
        t.swap_not_sent_title,
        t.swap_not_sent_body,
      ),
      OperationState.replaced => (
        PixStatusKind.warning,
        t.swap_replaced_title,
        t.swap_replaced_body,
      ),
      _ => (PixStatusKind.pending, t.swap_unknown_title, t.swap_unknown_body),
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/home');
      },
      child: SendStatusScaffold(
        actions: [
          ServiceCompanyInfoButton(
            operation: ServiceOperation.liquidSwap,
            supportCase: _supportCase(swap),
          ),
        ],
        status: PixStatusView(kind: kind, title: title, message: message),
        bottomAction: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state == OperationState.notSent)
              PrimaryButton(text: t.swap_not_sent_retry, onPressed: _swapAgain)
            else if (state == OperationState.replaced)
              PrimaryButton(
                text: t.send_unknown_home,
                onPressed: () => context.go('/home'),
              )
            else ...[
              PrimaryButton(
                text: t.ops_check_status,
                onPressed: _checking ? null : _check,
                isEnabled: !_checking,
                isLoading: _checking,
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => context.go('/home'),
                child: Text(t.send_unknown_home),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
