import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';

import 'payment_request_provider.dart';

enum NetworkType { bitcoin, liquid, unknown }

/// The network [request] pays on; unknown when the send flow cannot pay it
/// (Lightning, an address of another network, free text).
NetworkType networkTypeOf(ParsedPaymentRequest request) => switch (request) {
  ValidPaymentRequest(network: PaymentNetwork.bitcoin) => NetworkType.bitcoin,
  ValidPaymentRequest(network: PaymentNetwork.liquid) => NetworkType.liquid,
  InvalidPaymentRequest() => NetworkType.unknown,
};

class NetworkDetectionService {
  static const _tag = 'NetworkDetection';

  /// The network of the payment request in [input], read by the one parser
  /// of payment requests ([parsePaymentRequest]).
  static NetworkType detectNetworkType(String input) {
    final request = parseSendInput(input);
    if (request is InvalidPaymentRequest &&
        request.error != QrValidationErrorCode.empty) {
      AppLoggerService().debug(_tag, 'No network: ${request.error.name}');
    }
    return networkTypeOf(request);
  }
}

final networkDetectionProvider = Provider.family<NetworkType, String>((
  ref,
  address,
) {
  return NetworkDetectionService.detectNetworkType(address);
});
