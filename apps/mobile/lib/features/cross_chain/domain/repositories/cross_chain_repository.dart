import 'package:fpdart/fpdart.dart';

import '../entities/cross_chain_address_issue.dart';
import '../entities/cross_chain_failure.dart';
import '../entities/cross_chain_network.dart';
import '../entities/cross_chain_quote.dart';
import '../entities/cross_chain_transfer.dart';

/// Cross-chain USDT through SideShift, reached only through the Mooze
/// backend. The core keeps the transfers of the current wallet.
abstract class CrossChainRepository {
  /// Whether SideShift lets the user create transfers from where they are.
  /// Ask before showing a cross-chain flow.
  TaskEither<CrossChainFailure, bool> canCreateTransfers();

  /// The networks the app offers, in display order.
  TaskEither<CrossChainFailure, List<CrossChainNetworkInfo>> networks();

  /// Limits and rate between USDT-Liquid and [coin] on [network] in
  /// [direction]. [amount] is a decimal deposit amount; without it SideShift
  /// assumes 500 USD.
  TaskEither<CrossChainFailure, CrossChainPairLimits> pairLimits({
    required CrossChainDirection direction,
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

  /// Creates a transfer of [coin] on [network] to the wallet (it arrives as
  /// USDT-Liquid) and returns the deposit instructions. [refundAddress] is
  /// the user's address on [network] for refunds, if they gave one.
  TaskEither<CrossChainFailure, CrossChainTransfer> createReceive({
    required CrossChainNetwork network,
    CrossChainCoin coin = CrossChainCoin.usdt,
    String? refundAddress,
  });

  /// Every stored transfer of the wallet, most recent first.
  TaskEither<CrossChainFailure, List<CrossChainTransfer>> list();

  /// One stored transfer.
  TaskEither<CrossChainFailure, CrossChainTransfer?> get(String id);

  /// Tells SideShift where to return the deposit. The address must be on the
  /// deposit network.
  TaskEither<CrossChainFailure, CrossChainTransfer> setRefundAddress({
    required String id,
    required String address,
    String? memo,
  });

  /// Expires a transfer without a deposit. SideShift refuses it in the first
  /// 5 minutes.
  TaskEither<CrossChainFailure, CrossChainTransfer> cancel(String id);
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

/// Follows unfinished transfers until they end, like the peg tracker.
abstract class CrossChainTracker {
  /// Live view of the wallet's transfers, most recent first.
  Stream<List<CrossChainTransfer>> get transfers;

  /// The last known transfers.
  List<CrossChainTransfer> get current;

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
