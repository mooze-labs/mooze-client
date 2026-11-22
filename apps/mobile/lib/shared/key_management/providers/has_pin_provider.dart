import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pin_service_provider.dart';

final hasPinProvider = FutureProvider<bool>((ref) async {
  return ref.read(pinServiceProvider).hasPin();
});
