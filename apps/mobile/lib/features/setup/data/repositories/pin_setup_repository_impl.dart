import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';
import 'package:mooze_mobile/shared/key_management/store.dart';

import '../../domain/repositories/pin_setup_repository.dart';

class PinSetupRepositoryImpl implements PinSetupRepository {
  final PinStore _pinStore;

  PinSetupRepositoryImpl({required PinStore pinStore}) : _pinStore = pinStore;

  @override
  TaskEither<String, Unit> createPin(
    String pin, {
    required PinWriteAuthorization authorization,
  }) {
    return _pinStore.save(pin, authorization: authorization);
  }

  @override
  TaskEither<String, bool> validatePin(String pin) {
    return _pinStore.validate(pin);
  }
}
