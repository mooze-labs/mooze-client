import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/shared/access/pix_access_gate.dart';
import 'package:mooze_mobile/features/pix/shared/cpf/pix_charge_payer.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/receive_pix_screen.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/pix_confirmation_screen.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/screens/payment/pix_payment_screen.dart';

/// Routes of the deposit flow: the user adds money to their own Mooze wallet
/// with a real Pix charge created by the Mooze API.
///
/// The hub reaches this flow through `/pix/deposit`. With `?payer=other`
/// the same steps make a charge that another person pays.
///
/// Each screen sits behind [PixGate], as the hub screens are.
final receivePixRoutes = [
  GoRoute(
    path: "/pix/deposit",
    builder: (context, state) => PixGate(
      child: ReceivePixScreen(
        payer: PixChargePayer.fromQuery(state.uri.queryParameters),
      ),
    ),
  ),
  GoRoute(
    path: "/pix/confirm",
    builder: (context, state) => PixGate(
      child: PixConfirmationScreen(
        payer: PixChargePayer.fromQuery(state.uri.queryParameters),
      ),
    ),
  ),
  GoRoute(
    path: "/pix/payment/:transaction_id",
    builder: (context, state) => const PixGate(child: PixPaymentScreen()),
  ),
];
