import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_provider.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

class AmountDetectionResult {
  final int? amountInSats;
  final Asset? asset;
  final String? label;
  final String? message;

  const AmountDetectionResult({
    this.amountInSats,
    this.asset,
    this.label,
    this.message,
  });

  bool get hasAmount => amountInSats != null && amountInSats! > 0;

  @override
  String toString() =>
      'AmountDetectionResult(amount: $amountInSats sats, asset: $asset)';
}

class AmountDetectionService {
  /// The asset and the amount the payment request in [input] asks for, read
  /// by the one parser of payment requests ([parsePaymentRequest]).
  static AmountDetectionResult detectAmount(String input) =>
      resultOf(parseSendInput(input));

  /// What [request] asks for. A request the send flow cannot pay
  /// (Lightning, an unsupported asset, an invalid amount, a bech32 address
  /// in mixed case) asks for nothing: no asset, never L-BTC, and no amount.
  static AmountDetectionResult resultOf(ParsedPaymentRequest request) {
    return switch (request) {
      ValidPaymentRequest() => AmountDetectionResult(
        amountInSats: request.amount?.toInt(),
        asset: request.requestedAsset,
        label: request.label,
        message: request.message,
      ),
      InvalidPaymentRequest() => const AmountDetectionResult(),
    };
  }
}

final amountDetectionProvider = Provider.family<AmountDetectionResult, String>((
  ref,
  input,
) {
  return AmountDetectionService.detectAmount(input);
});
