import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/chain.dart';
import '../env.dart';

/// The network the app runs on: [Env.network] of this build. A provider,
/// so a test can run a screen on another network.
final appNetworkProvider = Provider<AppNetwork>((_) => Env.current.network);

extension AppNetworkKind on AppNetwork {
  /// True on testnet and regtest: coins without value, and no Pix or pegs.
  bool get isTest => this != AppNetwork.mainnet;
}
