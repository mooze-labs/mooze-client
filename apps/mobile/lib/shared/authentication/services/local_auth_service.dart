import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

abstract class LocalAuthenticationService {
  TaskEither<String, Unit> savePin(
    String pin, {
    required PinWriteAuthorization authorization,
  });
  TaskEither<String, bool> validatePin(String pin);
  Task<bool> isAuthenticated();
}
