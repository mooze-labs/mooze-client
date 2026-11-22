import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/shared/key_management/pin/pin_service.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

import '../../domain/repositories/pin_setup_repository.dart';

class PinSetupRepositoryImpl implements PinSetupRepository {
  final PinService _pins;

  PinSetupRepositoryImpl({required PinService pins}) : _pins = pins;

  @override
  TaskEither<String, Unit> createPin(
    String pin, {
    required PinWriteAuthorization authorization,
  }) {
    return _pins.create(pin, authorization: authorization);
  }
}
