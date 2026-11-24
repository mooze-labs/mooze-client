import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_form_session.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/widgets.dart';

import '../../widgets/send_funds/send_flow_parts.dart';
import 'transaction_sent_screen.dart';

/// Shown when a broadcast may or may not have reached the network.
///
/// It never offers to send again while the outcome is unknown: that could
/// pay twice. The only actions are checking the network and broadcasting
/// the identical signed transaction again, which cannot pay twice. Once
/// the core settles the payment, the screen shows what happened:
///
/// - sent: the success screen;
/// - not sent: a new send is safe, and the form comes back filled in;
/// - replaced: another transaction spent its coins.
class SendOutcomeUnknownScreen extends ConsumerStatefulWidget {
  const SendOutcomeUnknownScreen({
    super.key,
    required this.wallet,
    required this.asset,
    required this.amount,
    required this.destination,
  });

  /// The wallet whose send has the unknown outcome.
  final ChainId wallet;
  final Asset asset;
  final BigInt amount;
  final String destination;

  /// Opens over the review. The review below cannot be confirmed again:
  /// the journal blocks sends of the wallet while the outcome is unknown,
  /// and this screen leaves for home, not back to it.
  static Future<void> show(
    BuildContext context, {
    required ChainId wallet,
    required Asset asset,
    required BigInt amount,
    required String destination,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SendOutcomeUnknownScreen(
          wallet: wallet,
          asset: asset,
          amount: amount,
          destination: destination,
        ),
      ),
    );
  }

  @override
  ConsumerState<SendOutcomeUnknownScreen> createState() =>
      _SendOutcomeUnknownScreenState();
}

class _SendOutcomeUnknownScreenState
    extends ConsumerState<SendOutcomeUnknownScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // The record the core just wrote.
    Future.microtask(
      () => ref.read(outgoingOperationsProvider.notifier).reload(),
    );
  }

  /// The latest operation of the wallet that the core has not settled, or
  /// the latest one when all are settled.
  OutgoingOperation? _operation(List<OutgoingOperation> ops) {
    final mine = ops.where((o) => o.wallet == widget.wallet).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (mine.isEmpty) return null;
    return mine.firstWhere((o) => o.needsCheck, orElse: () => mine.first);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() =>
      _run(() => ref.read(outgoingOperationsProvider.notifier).checkStatus());

  Future<void> _rebroadcast(String localId) => _run(
    () => ref.read(outgoingOperationsProvider.notifier).rebroadcast(localId),
  );

  /// The send was proven not sent: the form comes back with its
  /// destination, asset and amount.
  void _sendAgain() {
    resetSendForm(ref);
    ref.read(selectedAssetProvider.notifier).state = widget.asset;
    ref.read(addressStateProvider.notifier).state = widget.destination;
    ref.read(amountStateProvider.notifier).state = widget.amount.toInt();
    context.go('/send-asset');
  }

  void _showSent(OutgoingOperation op) {
    TransactionSentScreen.show(
      context,
      asset: widget.asset,
      amount: widget.amount,
      destinationAddress: widget.destination,
      transactionId: op.txid,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final ops = ref.watch(outgoingOperationsProvider).valueOrNull ?? const [];
    final op = _operation(ops);

    ref.listen(outgoingOperationsProvider, (previous, next) {
      final before = previous?.valueOrNull == null
          ? null
          : _operation(previous!.valueOrNull!)?.state;
      final now = next.valueOrNull == null
          ? null
          : _operation(next.valueOrNull!);
      if (now == null || now.state == before) return;
      if (now.state == OperationState.succeeded ||
          now.state == OperationState.submitted) {
        _showSent(now);
      }
    });

    final state = op?.state;
    final (kind, title, message) = switch (state) {
      OperationState.notSent => (
        PixStatusKind.info,
        t.send_not_sent_title,
        t.send_not_sent_body,
      ),
      OperationState.replaced => (
        PixStatusKind.warning,
        t.send_replaced_title,
        t.send_replaced_body,
      ),
      _ => (PixStatusKind.pending, t.ops_unknown_title, t.ops_unknown_body),
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go('/home');
      },
      child: SendStatusScaffold(
        status: PixStatusView(kind: kind, title: title, message: message),
        bottomAction: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state == OperationState.notSent)
              PrimaryButton(text: t.send_not_sent_retry, onPressed: _sendAgain)
            else if (state == OperationState.replaced)
              PrimaryButton(
                text: t.send_unknown_home,
                onPressed: () => context.go('/home'),
              )
            else ...[
              PrimaryButton(
                text: t.ops_check_status,
                onPressed: _busy ? null : _check,
                isEnabled: !_busy,
                isLoading: _busy,
              ),
              if (op != null && op.outcomeUnknown) ...[
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => _rebroadcast(op.localId),
                  child: Text(t.send_unknown_rebroadcast),
                ),
              ],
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
