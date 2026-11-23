import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';

import 'payment_request_provider.dart';

/// The chain the send goes out on: the network of the payment request in
/// the form, Liquid while there is none. Lightning is never one: the parser
/// refuses it.
final selectedNetworkProvider = Provider<PaymentNetwork>((ref) {
  return switch (ref.watch(paymentRequestProvider)) {
    ValidPaymentRequest(:final network) => network,
    InvalidPaymentRequest() => PaymentNetwork.liquid,
  };
});
