import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

/// The support code of the user: the user id of the API.
///
/// The id never changes for a wallet, and the user service saves it on each
/// answer of `/users/me`. A saved id shows at once. Without one, the core
/// derives the same id from the recovery phrase, so the screen works
/// offline and for an account that the API refuses. Only when neither gives
/// it does the controller ask the API.
class UserIdController extends StateNotifier<AsyncValue<String?>> {
  final Ref _ref;

  static const _tag = 'UserId';

  UserIdController(this._ref) : super(const AsyncValue.loading()) {
    final saved = _ref.read(userIdStorageServiceProvider).read();
    if (saved != null) {
      state = AsyncValue.data(saved);
    } else {
      _findUserId();
    }
  }

  Future<void> _findUserId() async {
    state = const AsyncValue.loading();

    // Read now: the screen may close while the core answers.
    final core = _ref.read(moozeCoreProvider.future);
    final userService = _ref.read(userServiceProvider);
    final found = await AsyncValue.guard(() async {
      try {
        return await (await core).authUserId();
      } catch (e, st) {
        // The API still knows the id.
        AppLoggerService().caught(
          _tag,
          'the phrase gave no user id',
          e,
          stackTrace: st,
        );
      }
      final user = await userService.getUser().run();
      return user.fold((_) => null, (user) => user.id);
    });
    if (mounted) state = found;
  }

  Future<void> refresh() async {
    await _findUserId();
  }
}
