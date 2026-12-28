import 'package:fpdart/fpdart.dart';

import '../entities/cross_chain_address_issue.dart';
import '../entities/cross_chain_failure.dart';
import '../entities/cross_chain_network.dart';
import '../entities/cross_chain_quote.dart';
import '../entities/cross_chain_transfer.dart';
import '../entities/sideshift_swap.dart';

/// Cross-chain USDT through SideShift, reached only through the Mooze
/// backend. The core keeps the transfers of the current wallet.
abstract class CrossChainRepository {
  /// Whether SideShift lets the user create transfers from where they are.
  /// Ask before showing a cross-chain flow.
  TaskEither<CrossChainFailure, bool> canCreateTransfers();

  /// The networks the app offers, in display order.
  TaskEither<CrossChainFailure, List<CrossChainNetworkInfo>> networks();

  /// Limits and rate of a send of USDT-Liquid as [coin] on [network].
  /// [amount] is a decimal deposit amount; without it SideShift assumes
  /// 500 USD.
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? amount,
  });

  /// A fixed-rate quote to send [amountUnits] USDT-Liquid as [coin] on
  /// [network]. Creates nothing.
  TaskEither<CrossChainFailure, CrossChainQuote> sendQuote({
    required CrossChainNetwork network,
    required int amountUnits,
    CrossChainCoin coin = CrossChainCoin.usdt,
  });

  /// Creates the transfer of a confirmed quote and pays it from the wallet.
  /// Call only after the user confirmed [request]. Never retry on
  /// [CrossChainErrorCode.outcomeUnknown] or on
  /// [CrossChainSendResult.outcomeUnknown].
  TaskEither<CrossChainFailure, CrossChainSendResult> executeSend(
    CrossChainSendRequest request,
  );

  /// Every stored transfer of the wallet, most recent first.
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list();

  /// One stored transfer.
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id);
}

/// Pure checks of the core, synchronous.
abstract class CrossChainAddressRules {
  /// Null when [address] has a valid format on [network].
  CrossChainAddressIssue? check(CrossChainNetwork network, String address);

  /// External networks on which [address] has a valid format. An EVM
  /// address fits several: the user chooses, never the app.
  List<CrossChainNetwork> candidates(String address);

  /// USDT base units of a decimal text (8 decimals). Null when invalid or
  /// with more than 8 decimals.
  int? parseUnits(String text);

  /// Decimal text of USDT base units, without trailing zeros.
  String formatUnits(int units);
}

/// Swaps between the wallet's Bitcoin and Liquid wallets through SideShift:
/// BTC against USDt or DePix, both ways ([SideshiftSwapPair]). The core
/// checks every shift against the quote, stores it and tracks it with the
/// sends ([CrossChainTracker.swaps]).
abstract class SideshiftSwapRepository {
  /// Whether SideShift lets the user create shifts from where they are.
  /// False off mainnet, without asking.
  TaskEither<CrossChainFailure, bool> canSwap();

  /// Limits of [pair], in base units of the asset given.
  TaskEither<CrossChainFailure, SideshiftSwapLimits> limits(
    SideshiftSwapPair pair,
  );

  /// The largest amount the wallet can give in [pair], the deposit's fees
  /// aside.
  TaskEither<CrossChainFailure, int> maxDeposit(SideshiftSwapPair pair);

  /// A fixed-rate quote to give [depositUnits] in [pair], with what the
  /// deposit costs. Creates nothing.
  TaskEither<CrossChainFailure, SideshiftSwapQuote> quote(
    SideshiftSwapPair pair,
    int depositUnits,
  );

  /// Creates the shift of a confirmed quote, checks it, stores it and pays
  /// its deposit. Never call again after
  /// [CrossChainErrorCode.outcomeUnknown] or an outcome-unknown result.
  TaskEither<CrossChainFailure, SideshiftSwapResult> execute(
    SideshiftSwapOrder order,
  );
}

/// Follows unfinished transfers until they end, like the peg tracker.
///
/// The core stores and tracks the sends and the swaps of SideShift
/// together: [transfers] has the sends, [swaps] the swaps.
abstract class CrossChainTracker {
  /// Live view of the wallet's sends, most recent first.
  Stream<List<CrossChainTransfer>> get transfers;

  /// The last known sends.
  List<CrossChainTransfer> get current;

  /// Live view of the wallet's swaps between its chains, most recent first.
  Stream<List<SideshiftSwapTransfer>> get swaps;

  /// The last known swaps.
  List<SideshiftSwapTransfer> get currentSwaps;

  /// Adds or replaces one swap in the live view, right after it was paid.
  void upsertSwap(SideshiftSwapTransfer swap);

  /// Resumes tracking of the stored unfinished transfers. Call when the app
  /// is ready and when it returns to the foreground.
  Future<void> restore();

  /// Checks the unfinished transfers now, for example on a details screen.
  Future<void> refreshNow();

  /// Adds or replaces one transfer in the live view, for example right
  /// after it was created.
  void upsert(CrossChainTransfer transfer);

  /// Stops the timers.
  void dispose();
}
