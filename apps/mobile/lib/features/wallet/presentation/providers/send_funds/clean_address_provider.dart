import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';

import 'payment_request_provider.dart';

/// The address the send pays: the destination of the payment request in
/// the form, without scheme or query, in its canonical case. `BITCOIN:BC1Q…`
/// pays `bc1q…`, and so does `bc1q…?amount=1`.
///
/// An input that cannot be paid gives its destination as entered, so the
/// form check says why rather than asking for an address.
final cleanAddressProvider = Provider<String>((ref) {
  return switch (ref.watch(paymentRequestProvider)) {
    ValidPaymentRequest(:final address) => address,
    InvalidPaymentRequest(:final entered) => entered,
  };
});
