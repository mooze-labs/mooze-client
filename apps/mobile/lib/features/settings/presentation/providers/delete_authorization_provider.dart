import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/settings/domain/entities/delete_authorization.dart';
import 'package:mooze_mobile/shared/authorization/one_time_authorization.dart';

class DeleteAuthorizationNotifier
    extends OneTimeAuthorizationGate<DeleteAuthorization> {
  @override
  DeleteAuthorization create(String nonce, DateTime issuedAt) =>
      DeleteAuthorization(nonce: nonce, issuedAt: issuedAt);
}

final deleteAuthorizationProvider =
    NotifierProvider<DeleteAuthorizationNotifier, DeleteAuthorization?>(
      DeleteAuthorizationNotifier.new,
    );
