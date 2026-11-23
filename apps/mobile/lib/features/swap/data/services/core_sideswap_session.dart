import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/env.dart';

/// The single SideSwap connection of mooze-core.
///
/// Swaps and pegs share it. [connected] opens the connection when it is
/// closed. The core makes the call a no-op when the socket is open, so
/// every operation calls it first.
class CoreSideswapSession {
  CoreSideswapSession({
    required Future<MoozeCore> core,
    String? apiKey,
    String? url,
  }) : _core = core,
       apiKey = apiKey ?? Env.current.sideswapApiKey,
       url = url ?? Env.current.sideswapUrl {
    // Stops an unhandled-error report when the core fails before the first
    // call. Each call still sees the error when it awaits.
    _core.ignore();
  }

  final Future<MoozeCore> _core;

  /// SideSwap API key. Defaults to the key of [Env].
  final String apiKey;

  /// SideSwap endpoint. Defaults to the one of [Env]; null uses the core
  /// default.
  final String? url;

  /// The core, after the connection is open.
  Future<MoozeCore> connected() async {
    final core = await _core;
    await core.sideswapConnect(apiKey: apiKey, url: url);
    return core;
  }

  /// The core, without a connection check.
  Future<MoozeCore> get core => _core;
}
