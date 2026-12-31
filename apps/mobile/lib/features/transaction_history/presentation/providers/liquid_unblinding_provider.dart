import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show moozeCoreProvider;

/// What opens the amounts of the Liquid transaction [txid] in an explorer,
/// or null when the core has nothing to reveal: a send made before the app
/// kept it, or on another phone, and a swap.
///
/// Whoever has it sees the amounts, so it stays in memory while the details
/// are open, and goes into a link only when the user confirms it.
final liquidUnblindingProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, txid) async {
      final core = await ref.watch(moozeCoreProvider.future);
      return core.liquidUnblinding(txid: txid);
    });
