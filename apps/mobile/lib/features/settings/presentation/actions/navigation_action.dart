import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/settings/presentation/actions/action.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/pin_setup/pin_check_purpose.dart';

class Navigation extends SettingsActions {
  final String rota;
  final BuildContext context;
  final VerifyPinArgs? verifyPinArgs;
  final Object? args;

  Navigation({
    required this.rota,
    required this.context,
    this.verifyPinArgs,
    this.args,
  });

  @override
  void execute() {
    context.push(rota, extra: verifyPinArgs ?? args);
  }
}

class VerifyPinArgs {
  final Function()? onPinConfirmed;
  final bool? forceAuth;
  final bool? isAppResuming;
  final bool? canGoBack;

  /// See `VerifyPinScreen.purpose`: a sensitive action unless the caller
  /// says the check opens the app.
  final PinCheckPurpose purpose;

  VerifyPinArgs({
    this.onPinConfirmed,
    this.forceAuth,
    this.isAppResuming,
    this.canGoBack,
    this.purpose = PinCheckPurpose.sensitiveAction,
  });
}
