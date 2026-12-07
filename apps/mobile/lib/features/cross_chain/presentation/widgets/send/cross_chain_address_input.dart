import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/clipboard/clipboard_reader.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_network.dart';
import '../../../routes.dart';
import '../../controllers/send/cross_chain_send_controller.dart';
import '../../providers/send/cross_chain_send_providers.dart';
import 'cross_chain_send_format.dart';

/// The destination address of a cross-chain send.
///
/// The text goes to the controller exactly as typed, pasted or scanned:
/// a space or a line break is shown as an error, never trimmed. Below the
/// field, the issue of the address, and the networks it belongs to when it
/// is not on the chosen one. An address of several networks, or of
/// networks of several coins, never picks one: the user does.
class CrossChainAddressInput extends ConsumerStatefulWidget {
  const CrossChainAddressInput({super.key});

  @override
  ConsumerState<CrossChainAddressInput> createState() =>
      _CrossChainAddressInputState();
}

class _CrossChainAddressInputState
    extends ConsumerState<CrossChainAddressInput> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // The field comes back with the address when the form is rebuilt.
    _text.text = ref.read(crossChainSendControllerProvider).address;
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() => setState(() {});

  CrossChainSendController get _controller =>
      ref.read(crossChainSendControllerProvider.notifier);

  void _apply(String address) {
    if (_text.text != address) {
      _text.value = TextEditingValue(
        text: address,
        selection: TextSelection.collapsed(offset: address.length),
      );
    }
    _controller.setAddress(address);
  }

  Future<void> _paste() async {
    final text = await ClipboardReader.readText();
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      AppSnackBar.info(
        context,
        AppLocalizations.of(context).wallet_send_address_paste_empty,
      );
      return;
    }
    HapticFeedback.selectionClick();
    _apply(text);
  }

  void _clear() {
    HapticFeedback.selectionClick();
    _apply('');
  }

  Future<void> _scan() async {
    final code = await context.push<String>(CrossChainPaths.sendScan);
    if (!mounted || code == null) return;
    _apply(code);
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final state = ref.watch(crossChainSendControllerProvider);
    final enabled = !state.isBusy && !state.isFinished;
    final hasText = _text.text.isNotEmpty;
    final issue = _issueText(t, state);
    final textStyle = context.textTheme.bodyLarge?.copyWith(
      color: context.colors.textPrimary,
      height: 1.4,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SendSectionLabel(
          t.cross_chain_send_address_label,
          active: _focus.hasFocus,
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('cross_chain_address_field'),
          controller: _text,
          focusNode: _focus,
          enabled: enabled,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          cursorColor: context.colors.primaryColor,
          // Monospace once filled: users compare an address character by
          // character.
          style: textStyle?.copyWith(
            fontFamily: hasText ? 'monospace' : null,
            fontSize: hasText ? 14 : null,
            letterSpacing: hasText ? 0.2 : 0,
          ),
          decoration: InputDecoration(
            hintText: t.cross_chain_send_address_hint,
            hintStyle: textStyle?.copyWith(color: context.colors.textTertiary),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasText)
                    IconButton(
                      key: const ValueKey('cross_chain_address_clear'),
                      tooltip: t.wallet_send_address_clear,
                      onPressed: enabled ? _clear : null,
                      icon: PixIcon(
                        PixIcons.close,
                        size: 20,
                        color: context.colors.textTertiary,
                      ),
                    )
                  else
                    IconButton(
                      key: const ValueKey('cross_chain_address_paste'),
                      tooltip: t.wallet_send_address_paste,
                      onPressed: enabled ? _paste : null,
                      icon: PixIcon(
                        PixIcons.paste,
                        size: 20,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  IconButton(
                    key: const ValueKey('cross_chain_address_scan'),
                    tooltip: t.wallet_send_address_scan_qr,
                    onPressed: enabled ? _scan : null,
                    icon: PixIcon(
                      PixIcons.scan,
                      size: 20,
                      color: context.colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 48,
              minHeight: 48,
            ),
            border: _border(context),
            enabledBorder: _border(context, error: issue != null),
            focusedBorder: _border(
              context,
              focused: true,
              error: issue != null,
            ),
            disabledBorder: _border(context),
            filled: true,
            fillColor: GlassStyle.of(context).lensFill,
            contentPadding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
          ),
          minLines: 1,
          maxLines: 3,
          onChanged: _controller.setAddress,
        ),
        SizeFadeSwitcher(
          alignment: AlignmentDirectional.topStart,
          child: issue == null
              ? const SizedBox(key: ValueKey('none'), width: double.infinity)
              : _InlineError(key: ValueKey(issue), text: issue),
        ),
        if (state.suggestedNetworks.isNotEmpty) ...[
          const SizedBox(height: 12),
          _NetworkSuggestion(
            networks: state.suggestedNetworks,
            onUse: enabled ? _controller.selectRoute : null,
          ),
        ],
        if (state.addressStatus == CrossChainAddressStatus.chooseCoin) ...[
          const SizedBox(height: 12),
          SendNotice(
            key: const ValueKey('cross_chain_address_choose_coin'),
            icon: PixIcons.info,
            message: t.cross_chain_send_address_choose_coin,
          ),
        ],
      ],
    );
  }

  /// The issue of the address, in the user's language, or null.
  String? _issueText(AppLocalizations t, CrossChainSendState state) {
    final network = state.network?.displayName ?? '';
    return switch (state.addressStatus) {
      CrossChainAddressStatus.none ||
      CrossChainAddressStatus.valid ||
      CrossChainAddressStatus.chooseNetwork ||
      CrossChainAddressStatus.chooseCoin => null,
      CrossChainAddressStatus.whitespace =>
        t.cross_chain_send_address_whitespace,
      CrossChainAddressStatus.liquid => t.cross_chain_send_address_liquid,
      CrossChainAddressStatus.malformed => t.cross_chain_send_address_malformed(
        network,
      ),
      CrossChainAddressStatus.otherNetwork =>
        t.cross_chain_send_address_other_network(network),
      CrossChainAddressStatus.otherCoin =>
        t.cross_chain_send_address_other_coin(
          coinsText(t, [
            for (final coin in state.coins)
              if (coin != state.coin) coin,
          ]),
        ),
      CrossChainAddressStatus.unsupportedNetwork =>
        t.cross_chain_send_address_unsupported_network,
      CrossChainAddressStatus.noMatch => t.cross_chain_send_address_no_match,
    };
  }

  OutlineInputBorder _border(
    BuildContext context, {
    bool focused = false,
    bool error = false,
  }) {
    final Color color;
    final double width;
    if (error) {
      color = context.colors.negativeColor;
      width = focused ? 2 : 1.5;
    } else if (focused) {
      color = context.colors.primaryColor;
      width = 2;
    } else {
      color = AppSurfaces.hairline(context);
      width = 1;
    }
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: color, width: width),
    );
  }
}

/// The networks an address belongs to, with a button for each.
///
/// One network: a note to check that the card or wallet uses it. Several
/// (an EVM address): a warning that the wrong one can lose the money.
class _NetworkSuggestion extends StatelessWidget {
  const _NetworkSuggestion({required this.networks, required this.onUse});

  final List<CrossChainNetworkInfo> networks;
  final ValueChanged<CrossChainNetworkInfo>? onUse;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final several = networks.length > 1;
    return SendNotice(
      key: const ValueKey('cross_chain_network_suggestion'),
      icon: several ? PixIcons.warning : PixIcons.info,
      tone: several ? PixTone.warning : PixTone.neutral,
      title: several
          ? t.cross_chain_send_several_title
          : t.cross_chain_send_switch_title(networks.single.displayName),
      message: several
          ? t.cross_chain_send_several_body
          : t.cross_chain_send_switch_body,
      body: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final info in networks)
              OutlinedButton(
                key: ValueKey('cross_chain_use_${info.network.name}'),
                onPressed: onUse == null ? null : () => onUse!(info),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 48),
                  foregroundColor: context.colors.textPrimary,
                  side: BorderSide(color: AppSurfaces.hairline(context)),
                  shape: const StadiumBorder(),
                ),
                child: Text(t.cross_chain_send_switch_action(info.displayName)),
              ),
          ],
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.negativeColor;
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: PixIcon(PixIcons.error, size: 15, color: color),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: context.textTheme.bodySmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
