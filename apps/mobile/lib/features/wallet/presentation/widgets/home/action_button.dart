import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_entry_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets.dart';

const double buttonVerticalPadding = 16.0;
const double borderRadius = 8.0;
const double sectionTitleFontSize = 16.0;

/// Opens the Liquid receive screen, or the choice with the cross-chain
/// receive where that flow is on.
class ReceiveButton extends ConsumerStatefulWidget {
  const ReceiveButton({super.key});

  @override
  ConsumerState<ReceiveButton> createState() => _ReceiveButtonState();
}

class _ReceiveButtonState extends ConsumerState<ReceiveButton> {
  Future<void> _handlePress(BuildContext context) async {
    final networks =
        ref.read(crossChainNetworksProvider).valueOrNull ?? const [];
    await openReceiveEntry(context, networks);
  }

  @override
  Widget build(BuildContext context) {
    // Loads the networks before the tap.
    ref.watch(crossChainNetworksProvider);
    return SecondaryButton(
      text: AppLocalizations.of(context).wallet_action_receive,
      onPressed: () => _handlePress(context),
    );
  }
}

/// Opens the Liquid send form, or the choice with the cross-chain send
/// where that flow is on.
class SendButton extends ConsumerStatefulWidget {
  const SendButton({super.key});

  @override
  ConsumerState<SendButton> createState() => _SendButtonState();
}

class _SendButtonState extends ConsumerState<SendButton> {
  Future<void> _handlePress(BuildContext context) async {
    final networks =
        ref.read(crossChainNetworksProvider).valueOrNull ?? const [];
    await openSendEntry(context, networks);
  }

  @override
  Widget build(BuildContext context) {
    // Loads the networks before the tap.
    ref.watch(crossChainNetworksProvider);
    return PrimaryButton(
      text: AppLocalizations.of(context).wallet_action_send,
      onPressed: () => _handlePress(context),
    );
  }
}
