import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/env.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';

import 'address_provider.dart';

/// [input] as the send flow reads it: by the one parser of payment
/// requests, for the network the app runs on.
ParsedPaymentRequest parseSendInput(String input) =>
    parsePaymentRequest(input, network: Env.current.network);

/// The payment request in the send form, read once for all its readers:
/// the destination, its network, the asset and the amount it asks for, or
/// why it cannot be paid.
final paymentRequestProvider = Provider<ParsedPaymentRequest>(
  (ref) => parseSendInput(ref.watch(addressStateProvider)),
);
