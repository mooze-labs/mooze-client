import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import 'address_controller_provider.dart';
import 'address_provider.dart';
import 'amount_detection_provider.dart';
import 'amount_provider.dart';
import 'detected_amount_provider.dart';
import 'network_detection_provider.dart';
import 'payment_input.dart';
import 'qr_validation_service.dart';
import 'selected_asset_provider.dart';
import 'send_form_session.dart';
import 'send_validation_controller.dart';

/// Applies a scanned, pasted or deep-linked payment request (plain address,
/// BIP21 `bitcoin:` URI or `liquidnetwork:` URI) to the send-funds form.
///
/// One entry point for every source so the QR scanner, the clipboard paste
/// button, the clipboard suggestion banner and incoming deep links all behave
/// the same: validate, keep the full URI in its canonical case
/// ([normalizePaymentInput]) in [addressStateProvider] (so the amount and
/// asset detection keep working), show only the bare address in the text
/// field, and switch the selected asset to the detected network.
class PaymentRequestApplier {
  PaymentRequestApplier._();

  static const _uriPrefixes = ['bitcoin:', 'liquidnetwork:', 'liquid:'];

  /// Validates [raw] and, when valid, writes it into the send form.
  ///
  /// Returns the validation result. `isValid == false` means nothing was
  /// applied and the caller should surface `result.localize(context)`.
  static QrValidationResult apply(WidgetRef ref, String raw) {
    final result = QrValidationService.validateQrData(raw.trim());
    if (!result.isValid) return result;

    // MAX belongs to the previous destination. Reset it for every applied
    // request, whatever the asset: `_switchTo` returns early when the asset
    // does not change, and a request with an amount must never drain.
    ref.read(maxSendRequestedProvider.notifier).state = false;

    final cleaned = result.cleanedData ?? raw.trim();
    ref.read(addressStateProvider.notifier).state = cleaned;

    final controller = ref.read(addressControllerProvider);
    final display = displayAddress(cleaned);
    controller.text = display;
    controller.selection = TextSelection.collapsed(offset: display.length);

    ref.invalidate(detectedAmountProvider);
    autoSwitchAsset(ref, cleaned);
    ref.read(sendValidationControllerProvider.notifier).validateTransaction();
    return result;
  }

  /// Strips a BIP21-style scheme and query so only the address is shown.
  ///
  /// The address is shown in its canonical case, the one that is paid. A
  /// bech32 address in mixed case is shown as entered.
  static String displayAddress(String input) {
    final data = normalizePaymentInput(input).getOrElse((_) => input);
    final lower = data.toLowerCase();
    if (!_uriPrefixes.any(lower.startsWith)) return data;
    try {
      return Uri.parse(data).path;
    } catch (_) {
      return data;
    }
  }

  /// Switches the selected asset to match the network found in [data].
  ///
  /// A BIP21 asset hint wins. Otherwise a Bitcoin address selects BTC and a
  /// Liquid address selects L-BTC, but only when the current selection is
  /// already a native coin, so a user who picked a Liquid token keeps it.
  ///
  /// A switch puts the amount and "max" back to zero, as a manual choice of
  /// the asset does: they were in the units and the balance of the other
  /// asset. An amount in a BIP21 request still applies. Without a switch,
  /// the amount stays.
  static void autoSwitchAsset(WidgetRef ref, String data) {
    if (data.isEmpty) return;

    final detected = AmountDetectionService.detectAmount(data);
    if (detected.asset != null) {
      _switchTo(ref, detected.asset!);
      return;
    }

    final networkType = NetworkDetectionService.detectNetworkType(data);
    final current = ref.read(selectedAssetProvider);
    if (current != Asset.btc && current != Asset.lbtc) return;

    final next = switch (networkType) {
      NetworkType.bitcoin => Asset.btc,
      NetworkType.liquid => Asset.lbtc,
      NetworkType.unknown => null,
    };
    if (next != null) _switchTo(ref, next);
  }

  /// Selects [asset], with an empty amount, when it is not selected yet.
  static void _switchTo(WidgetRef ref, Asset asset) {
    if (ref.read(selectedAssetProvider) == asset) return;
    resetSendForm(ref, scope: SendFormResetScope.amount);
    ref.read(selectedAssetProvider.notifier).state = asset;
  }
}
