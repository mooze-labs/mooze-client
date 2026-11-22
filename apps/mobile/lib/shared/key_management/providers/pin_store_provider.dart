import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/key_management/pin_write_authorization.dart';

import '../store.dart';

import 'key_store_provider.dart';

final pinStoreProvider = Provider<PinStore>((ref) {
  final keyStore = ref.read(keyStoreProvider);
  return PinStoreImpl(
    keyStore: keyStore,
    redeemChange: (token) =>
        ref.read(pinChangeAuthorizationProvider.notifier).redeem(token),
  );
});
