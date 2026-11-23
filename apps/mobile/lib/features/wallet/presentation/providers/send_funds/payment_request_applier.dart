import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import 'address_controller_provider.dart';
import 'address_provider.dart';
import 'amount_provider.dart';
import 'detected_amount_provider.dart';
import 'payment_request_provider.dart';
import 'qr_validation_service.dart';
import 'selected_asset_provider.dart';
import 'send_form_session.dart';
import 'send_validation_controller.dart';

/// Applies a scanned, pasted or deep-linked payment request (plain address,
/// BIP21 `bitcoin:` URI or `liquidnetwork:` URI) to the send-funds form.
///
/// One entry point for every source so the QR scanner, the clipboard paste
/// button, the clipboard suggestion banner and incoming deep links all behave
/// the same: read the request once with the one parser
/// ([parsePaymentRequest]), keep it whole in its canonical case in
/// [addressStateProvider] (so the amount and asset detection keep working),
/// show only the address paid in the text field, and switch the selected
/// asset to the one the request asks for.
class PaymentRequestApplier {
  PaymentRequestApplier._();

  /// Reads [raw] and, when it is valid, writes it into the send form.
  ///
  /// Returns the validation result. `isValid == false` means nothing was
  /// applied and the caller should surface `result.localize(context)`.
  static QrValidationResult apply(WidgetRef ref, String raw) {
    final request = parseSendInput(raw);
    final result = QrValidationResult.of(request);
    if (request is! ValidPaymentRequest) return result;

    // MAX belongs to the previous destination. Reset it for every applied
    // request, whatever the asset: `_switchTo` returns early when the asset
    // does not change, and a request with an amount must never drain.
    ref.read(maxSendRequestedProvider.notifier).state = false;

    ref.read(addressStateProvider.notifier).state = request.canonical;

    final controller = ref.read(addressControllerProvider);
    controller.text = request.address;
    controller.selection = TextSelection.collapsed(
      offset: request.address.length,
    );

    ref.invalidate(detectedAmountProvider);
    _switchFor(ref, request);
    ref.read(sendValidationControllerProvider.notifier).validateTransaction();
    return result;
  }

  /// The address of [input] as the field shows it: the address paid, in
  /// its canonical case, with no scheme or query. An input that cannot be
  /// paid is shown as entered.
  static String displayAddress(String input) {
    return switch (parseSendInput(input)) {
      ValidPaymentRequest(:final address) => address,
      InvalidPaymentRequest(:final entered) => entered,
    };
  }

  /// Switches the selected asset to match the payment request in [data].
  ///
  /// An input that cannot be paid switches nothing.
  static void autoSwitchAsset(WidgetRef ref, String data) {
    if (parseSendInput(data) case final ValidPaymentRequest request) {
      _switchFor(ref, request);
    }
  }

  /// The asset the request asks for wins. Otherwise a Bitcoin address
  /// selects BTC and a Liquid address selects L-BTC, but only when the
  /// current selection is already a native coin, so a user who picked a
  /// Liquid token keeps it.
  ///
  /// A switch puts the amount and "max" back to zero, as a manual choice of
  /// the asset does: they were in the units and the balance of the other
  /// asset. An amount in a BIP21 request still applies. Without a switch,
  /// the amount stays.
  static void _switchFor(WidgetRef ref, ValidPaymentRequest request) {
    if (request.requestedAsset case final asset?) {
      _switchTo(ref, asset);
      return;
    }
    final current = ref.read(selectedAssetProvider);
    if (current != Asset.btc && current != Asset.lbtc) return;
    _switchTo(ref, request.network.coin);
  }

  /// Selects [asset], with an empty amount, when it is not selected yet.
  static void _switchTo(WidgetRef ref, Asset asset) {
    if (ref.read(selectedAssetProvider) == asset) return;
    resetSendForm(ref, scope: SendFormResetScope.amount);
    ref.read(selectedAssetProvider.notifier).state = asset;
  }
}
