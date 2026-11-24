import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/settings/domain/entities/security_settings_authorization.dart';
import 'package:mooze_mobile/shared/authorization/one_time_authorization.dart';

class SecuritySettingsAuthorizationNotifier
    extends OneTimeAuthorizationGate<SecuritySettingsAuthorization> {
  @override
  SecuritySettingsAuthorization create(String nonce, DateTime issuedAt) =>
      SecuritySettingsAuthorization(nonce: nonce, issuedAt: issuedAt);
}

final securitySettingsAuthorizationProvider =
    NotifierProvider<
      SecuritySettingsAuthorizationNotifier,
      SecuritySettingsAuthorization?
    >(SecuritySettingsAuthorizationNotifier.new);
