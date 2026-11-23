import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_provider.dart';

final detectedAmountProvider = Provider<AmountDetectionResult>((ref) {
  return AmountDetectionService.resultOf(ref.watch(paymentRequestProvider));
});

final hasPreDefinedAmountProvider = Provider<bool>((ref) {
  final detectedAmount = ref.watch(detectedAmountProvider);
  return detectedAmount.hasAmount;
});
