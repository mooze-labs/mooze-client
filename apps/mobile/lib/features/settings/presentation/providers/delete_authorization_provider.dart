import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/settings/domain/entities/delete_authorization.dart';

/// Holds the one outstanding [DeleteAuthorization], in memory only.
///
/// It is not auto-disposed: the token must survive the hand-over from the
/// PIN screen to the deleting screen.
class DeleteAuthorizationNotifier extends Notifier<DeleteAuthorization?> {
  @override
  DeleteAuthorization? build() => null;

  /// Issues a new token and makes it the only valid one.
  DeleteAuthorization issue() {
    final token = DeleteAuthorization.issue(ref.read(clockProvider).now());
    state = token;
    return token;
  }

  /// Whether [presented] is the outstanding token and still fresh. Does not
  /// consume it.
  bool accepts(DeleteAuthorization? presented) {
    final outstanding = state;
    if (presented == null || outstanding == null) return false;
    if (presented.nonce != outstanding.nonce) return false;
    return outstanding.isFreshAt(ref.read(clockProvider).now());
  }

  /// Consumes [presented] when [accepts] holds. Returns whether it did.
  bool redeem(DeleteAuthorization? presented) {
    if (!accepts(presented)) return false;
    state = null;
    return true;
  }
}

final deleteAuthorizationProvider =
    NotifierProvider<DeleteAuthorizationNotifier, DeleteAuthorization?>(
      DeleteAuthorizationNotifier.new,
    );
