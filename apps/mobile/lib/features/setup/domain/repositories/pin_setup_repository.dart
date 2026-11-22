import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

abstract class PinSetupRepository {
  TaskEither<String, Unit> createPin(
    String pin, {
    required PinWriteAuthorization authorization,
  });
  TaskEither<String, bool> validatePin(String pin);
}
