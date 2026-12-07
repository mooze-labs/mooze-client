import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/qr_scanner_view.dart';

import '../../../di/cross_chain_providers.dart';
import '../../widgets/send/cross_chain_send_format.dart';

/// Camera step of the cross-chain send.
///
/// It reads one code and pops with its address. The send form checks the
/// address like a pasted one, so a code of the wrong network shows the
/// same message.
class CrossChainSendScanScreen extends ConsumerStatefulWidget {
  const CrossChainSendScanScreen({super.key, this.debugPreview});

  /// Stands in for the camera preview, which needs a device.
  @visibleForTesting
  final Widget? debugPreview;

  @override
  ConsumerState<CrossChainSendScanScreen> createState() =>
      _CrossChainSendScanScreenState();
}

class _CrossChainSendScanScreenState
    extends ConsumerState<CrossChainSendScanScreen> {
  bool _found = false;

  void _onCode(String code) {
    // The camera reports continuously: one code closes the screen.
    if (_found) return;
    setState(() => _found = true);
    HapticFeedback.mediumImpact();
    context.pop(addressFromScan(code));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final networks =
        ref.watch(crossChainNetworksProvider).valueOrNull ?? const [];
    return QrScannerView(
      title: t.cross_chain_send_scan_title,
      hint: t.qr_scanner_position_hint,
      detail: networks.isEmpty
          ? null
          : t.cross_chain_send_scan_detail(networkNamesText(t, networks)),
      found: _found,
      detectionSpeed: DetectionSpeed.noDuplicates,
      onCode: _onCode,
      debugPreview: widget.debugPreview,
    );
  }
}

/// Payment URI schemes of the offered networks and their families. A code
/// that starts with one carries the address after the colon.
const _uriSchemes = {
  'tron',
  'solana',
  'ethereum',
  'bnb',
  'polygon',
  'arbitrum',
  'optimism',
  'avalanche',
  'ton',
};

/// The address of a scanned code.
///
/// A payment URI (`solana:<address>?amount=1`, `ethereum:<address>@1`)
/// gives its address; any amount in it is dropped, because the user types
/// the amount. Anything else comes back as it was read, spaces included:
/// the form shows them as an error, it never trims them.
String addressFromScan(String code) {
  final colon = code.indexOf(':');
  if (colon <= 0) return code;
  final scheme = code.substring(0, colon).toLowerCase();
  if (!_uriSchemes.contains(scheme)) return code;
  var rest = code.substring(colon + 1);
  if (rest.startsWith('//')) rest = rest.substring(2);
  // `ton://transfer/<address>`.
  if (rest.startsWith('transfer/')) rest = rest.substring('transfer/'.length);
  final end = rest.indexOf(RegExp('[?@/]'));
  return end < 0 ? rest : rest.substring(0, end);
}
