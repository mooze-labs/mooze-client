import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/features/pix/human_verification/presentation/screens/human_verification_intro_screen.dart';
import 'package:mooze_mobile/features/pix/human_verification/presentation/screens/human_verification_payment_screen.dart';
import 'package:mooze_mobile/features/pix/human_verification/presentation/screens/human_verification_code_screen.dart';
import 'package:mooze_mobile/features/pix/human_verification/presentation/screens/human_verification_success_screen.dart';

/// The human verification pays with Pix, so it sits behind [PixGate] too.
final humanVerificationRoutes = [
  GoRoute(
    path: "/human-verification",
    builder: (context, state) => PixGate(child: HumanVerificationIntroScreen()),
  ),
  GoRoute(
    path: "/human-verification/payment",
    builder: (context, state) =>
        PixGate(child: HumanVerificationPaymentScreen()),
  ),
  GoRoute(
    path: "/human-verification/code",
    builder: (context, state) => PixGate(child: HumanVerificationCodeScreen()),
  ),
  GoRoute(
    path: "/human-verification/success",
    builder: (context, state) =>
        PixGate(child: HumanVerificationSuccessScreen()),
  ),
];
