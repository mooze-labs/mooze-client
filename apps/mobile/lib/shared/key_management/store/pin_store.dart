import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

abstract class PinStore {
  /// Failure of a write without a valid [PinWriteAuthorization].
  static const String unauthorized = 'pin_write_unauthorized';

  /// Writes [pin] when [authorization] allows it: an [InitialPinSetup] only
  /// while no PIN is stored, a [PinChangeAuthorization] only over an
  /// existing PIN and only once. Anything else fails with [unauthorized]
  /// and writes nothing.
  TaskEither<String, Unit> save(
    String pin, {
    required PinWriteAuthorization authorization,
  });
  TaskEither<String, bool> validate(String pin);
  Task<bool> hasPin();
  TaskEither<String, Unit> deletePin();
}
