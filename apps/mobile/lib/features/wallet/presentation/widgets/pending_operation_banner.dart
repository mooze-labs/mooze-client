import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';

import '../providers/outgoing_operations_provider.dart';
import 'send_funds/send_flow_parts.dart';

/// Tells the user that a payment's outcome is not known yet, and that it
/// must not be sent again, with a "Check status" action.
///
/// It shows while any operation of [wallet] (or of any wallet, without
/// one) has an unknown outcome, and goes away once the core settles it.
class PendingOperationBanner extends ConsumerStatefulWidget {
  const PendingOperationBanner({super.key, this.wallet});

  final ChainId? wallet;

  @override
  ConsumerState<PendingOperationBanner> createState() =>
      _PendingOperationBannerState();
}

class _PendingOperationBannerState
    extends ConsumerState<PendingOperationBanner> {
  bool _checking = false;

  Future<void> _check() async {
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
    final pending = ops
        .where(
          (o) =>
              o.outcomeUnknown &&
              (widget.wallet == null || o.wallet == widget.wallet),
        )
        .firstOrNull;
    final (title, message) = switch (pending?.kind) {
      OperationKind.assetSwap => (t.swap_unknown_title, t.swap_unknown_body),
      OperationKind.pegIn ||
      OperationKind.pegOut => (t.peg_unknown_title, t.peg_unknown_body),
      _ => (t.ops_unknown_title, t.ops_unknown_body),
    };
    return SizeFadeSwitcher(
      alignment: Alignment.topCenter,
      child: pending == null
          ? const SizedBox(key: ValueKey('none'), width: double.infinity)
          : Padding(
              key: const ValueKey('pending'),
              padding: const EdgeInsets.only(bottom: 16),
              child: SendNotice(
                icon: PixIcons.info,
                tone: PixTone.warning,
                title: title,
                message: message,
                body: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: _checking ? null : _check,
                    child: Text(t.ops_check_status),
                  ),
                ),
              ),
            ),
    );
  }
}
