import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_underline_field.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/clipboard/clipboard_reader.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../../cross_chain_error_text.dart';
import '../../providers/transfer/cross_chain_transfer_actions.dart';
import 'cross_chain_transfer_labels.dart';

/// Asks for the address where SideShift returns a deposit that waits for a
/// refund. The address is on the [network] of the deposit and is checked
/// before it leaves the app.
///
/// On TON and Stellar it also takes an optional memo: an exchange address
/// there credits a refund only with its memo. Elsewhere there is no memo
/// field, and no memo goes.
///
/// On the details of a transfer it stands in its own glass panel, with its
/// title. In a sheet ([framed] off) the sheet's header holds the title.
class CrossChainRefundForm extends ConsumerStatefulWidget {
  const CrossChainRefundForm({
    super.key,
    required this.transferId,
    required this.network,
    this.framed = true,
    this.message,
    this.autofocus = false,
    this.onSaved,
  });

  final String transferId;

  /// The network of the deposit, where the refund goes.
  final CrossChainNetwork network;

  /// Whether the form stands in its own glass panel, with its title.
  final bool framed;

  /// Why the address matters here. Defaults to the text for a deposit that
  /// waits for its refund.
  final String? message;

  /// Whether the address field takes the focus when the form opens.
  final bool autofocus;

  /// Called once SideShift took the address, for example to close a sheet.
  final VoidCallback? onSaved;

  @override
  ConsumerState<CrossChainRefundForm> createState() =>
      _CrossChainRefundFormState();
}

class _CrossChainRefundFormState extends ConsumerState<CrossChainRefundForm> {
  final _address = TextEditingController();
  final _memo = TextEditingController();

  bool get _usesMemo => crossChainNetworkUsesMemo(widget.network);

  @override
  void dispose() {
    _address.dispose();
    _memo.dispose();
    super.dispose();
  }

  CrossChainTransferActions get _actions =>
      ref.read(crossChainTransferActionsProvider(widget.transferId).notifier);

  Future<void> _paste() async {
    final text = await ClipboardReader.readText();
    if (!mounted || text == null) return;
    _address.text = text;
    _actions.refundAddressChanged();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final t = AppLocalizations.of(context);
    final result = await _actions.sendRefundAddress(
      network: widget.network,
      address: _address.text,
      memo: _usesMemo ? _memo.text.trim() : null,
    );
    if (!mounted) return;
    switch (result) {
      case CrossChainActionDone():
        AppSnackBar.success(context, t.cross_chain_transfer_refund_saved);
        widget.onSaved?.call();
      case CrossChainActionRefused(:final failure):
        AppSnackBar.error(context, crossChainErrorText(t, failure));
      case CrossChainActionInvalid() || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(
      crossChainTransferActionsProvider(widget.transferId),
    );
    final network = crossChainNetworkName(widget.network);
    final issue = state.refundIssue;

    final form = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.framed) ...[
          Text(
            t.cross_chain_transfer_refund_title,
            style: context.textTheme.titleSmall?.copyWith(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          widget.message ?? t.cross_chain_transfer_refund_message(network),
          style: context.textTheme.bodySmall?.copyWith(
            color: context.colors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        PixUnderlineField(
          key: const ValueKey('cross_chain_refund_address'),
          controller: _address,
          autofocus: widget.autofocus,
          hintText: t.cross_chain_transfer_refund_hint(network),
          errorText: issue == null
              ? null
              : crossChainRefundIssueText(t, issue, widget.network),
          textInputAction: _usesMemo
              ? TextInputAction.next
              : TextInputAction.done,
          onChanged: (_) => _actions.refundAddressChanged(),
          onSubmitted: _usesMemo ? null : _submit,
          suffixIcon: IconButton(
            onPressed: state.busy ? null : _paste,
            tooltip: t.cross_chain_transfer_paste,
            icon: PixIcon(
              PixIcons.paste,
              size: 18,
              color: context.colors.textSecondary,
            ),
          ),
        ),
        if (_usesMemo) ...[
          const SizedBox(height: 8),
          PixUnderlineField(
            key: const ValueKey('cross_chain_refund_memo'),
            controller: _memo,
            hintText: t.cross_chain_transfer_refund_memo_hint,
            textInputAction: TextInputAction.done,
            readOnly: state.busy,
            onSubmitted: _submit,
          ),
          const SizedBox(height: 8),
          Text(
            t.cross_chain_transfer_refund_memo_help,
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.textSecondary,
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 16),
        PrimaryButton(
          text: t.cross_chain_transfer_refund_submit,
          isLoading: state.sendingRefundAddress,
          isEnabled: !state.busy,
          onPressed: state.busy ? null : _submit,
        ),
      ],
    );
    if (!widget.framed) return form;
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: form,
    );
  }
}
