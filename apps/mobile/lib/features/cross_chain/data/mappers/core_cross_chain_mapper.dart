import 'dart:async';

import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../domain/entities/cross_chain_address_issue.dart';
import '../../domain/entities/cross_chain_failure.dart';
import '../../domain/entities/cross_chain_network.dart';
import '../../domain/entities/cross_chain_quote.dart';
import '../../domain/entities/cross_chain_transfer.dart';
import '../../domain/entities/sideshift_swap.dart';

// Mapping between the bridge DTOs of `mooze-app` and the domain of the
// feature. Only `data/` sees the DTOs.

CrossChainNetwork crossChainNetworkFromDto(StableNetworkDto dto) =>
    switch (dto) {
      StableNetworkDto.liquid => CrossChainNetwork.liquid,
      StableNetworkDto.ethereum => CrossChainNetwork.ethereum,
      StableNetworkDto.tron => CrossChainNetwork.tron,
      StableNetworkDto.bsc => CrossChainNetwork.bsc,
      StableNetworkDto.solana => CrossChainNetwork.solana,
      StableNetworkDto.polygon => CrossChainNetwork.polygon,
      StableNetworkDto.arbitrum => CrossChainNetwork.arbitrum,
      StableNetworkDto.optimism => CrossChainNetwork.optimism,
      StableNetworkDto.avalanche => CrossChainNetwork.avalanche,
      StableNetworkDto.ton => CrossChainNetwork.ton,
      StableNetworkDto.base => CrossChainNetwork.base,
      StableNetworkDto.stellar => CrossChainNetwork.stellar,
    };

StableNetworkDto crossChainNetworkToDto(CrossChainNetwork network) =>
    switch (network) {
      CrossChainNetwork.liquid => StableNetworkDto.liquid,
      CrossChainNetwork.ethereum => StableNetworkDto.ethereum,
      CrossChainNetwork.tron => StableNetworkDto.tron,
      CrossChainNetwork.bsc => StableNetworkDto.bsc,
      CrossChainNetwork.solana => StableNetworkDto.solana,
      CrossChainNetwork.polygon => StableNetworkDto.polygon,
      CrossChainNetwork.arbitrum => StableNetworkDto.arbitrum,
      CrossChainNetwork.optimism => StableNetworkDto.optimism,
      CrossChainNetwork.avalanche => StableNetworkDto.avalanche,
      CrossChainNetwork.ton => StableNetworkDto.ton,
      CrossChainNetwork.base => StableNetworkDto.base,
      CrossChainNetwork.stellar => StableNetworkDto.stellar,
    };

CrossChainCoin crossChainCoinFromDto(StableCoinDto dto) => switch (dto) {
  StableCoinDto.usdt => CrossChainCoin.usdt,
  StableCoinDto.usdc => CrossChainCoin.usdc,
};

StableCoinDto crossChainCoinToDto(CrossChainCoin coin) => switch (coin) {
  CrossChainCoin.usdt => StableCoinDto.usdt,
  CrossChainCoin.usdc => StableCoinDto.usdc,
};

CrossChainPhase crossChainPhaseFromDto(TransferPhaseDto dto) => switch (dto) {
  TransferPhaseDto.awaitingDeposit => CrossChainPhase.awaitingDeposit,
  TransferPhaseDto.depositDetected => CrossChainPhase.depositDetected,
  TransferPhaseDto.processing => CrossChainPhase.processing,
  TransferPhaseDto.sending => CrossChainPhase.sending,
  TransferPhaseDto.completed => CrossChainPhase.completed,
  TransferPhaseDto.refunding => CrossChainPhase.refunding,
  TransferPhaseDto.refunded => CrossChainPhase.refunded,
  TransferPhaseDto.expired => CrossChainPhase.expired,
  TransferPhaseDto.needsAttention => CrossChainPhase.needsAttention,
  TransferPhaseDto.failed => CrossChainPhase.failed,
};

CrossChainAddressIssue crossChainAddressIssueFromDto(AddressIssueDto dto) =>
    switch (dto) {
      AddressIssueDto.empty => CrossChainAddressIssue.empty,
      AddressIssueDto.whitespace => CrossChainAddressIssue.whitespace,
      AddressIssueDto.otherNetwork => CrossChainAddressIssue.otherNetwork,
      AddressIssueDto.malformed => CrossChainAddressIssue.malformed,
      AddressIssueDto.liquid => CrossChainAddressIssue.liquid,
    };

CrossChainNetworkInfo crossChainNetworkInfoFromDto(CrossChainNetworkDto dto) =>
    CrossChainNetworkInfo(
      network: crossChainNetworkFromDto(dto.network),
      coin: crossChainCoinFromDto(dto.coin),
      displayName: dto.displayName,
      tokenStandard: dto.tokenStandard,
      needsMemo: dto.needsMemo,
    );

CrossChainPairLimits crossChainPairLimitsFromDto(CrossChainPairDto dto) =>
    CrossChainPairLimits(min: dto.min, max: dto.max, rate: dto.rate);

CrossChainQuote crossChainQuoteFromDto(CrossChainQuoteDto dto) =>
    CrossChainQuote(
      quoteId: dto.quoteId,
      network: crossChainNetworkFromDto(dto.network),
      coin: crossChainCoinFromDto(dto.coin),
      depositUnits: _int(dto.depositUnits),
      settleAmount: dto.settleAmount,
      rate: dto.rate,
      expiresAt: _time(dto.expiresAtMs),
      feeEstimateSat: _int(dto.feeEstimateSat),
      missingFeeSat: switch (dto.missingFeeSat) {
        final missing? => _int(missing),
        null => null,
      },
    );

CrossChainSendRequestDto crossChainSendRequestToDto(
  CrossChainSendRequest request,
) => CrossChainSendRequestDto(
  quoteId: request.quoteId,
  coin: crossChainCoinToDto(request.coin),
  network: crossChainNetworkToDto(request.network),
  // The address and the memo go exactly as the user confirmed them.
  destination: request.destination,
  destinationMemo: request.destinationMemo,
  depositUnits: BigInt.from(request.depositUnits),
  maxFeeSat: BigInt.from(request.maxFeeSat),
);

CrossChainSendResult crossChainSendResultFromDto(CrossChainSendResultDto dto) =>
    CrossChainSendResult(
      transfer: crossChainTransferFromDto(dto.transfer),
      txid: dto.txid,
      outcomeUnknown: dto.outcomeUnknown,
    );

/// True for a swap between the wallet's chains, false for a send.
bool isSideshiftSwapDto(CrossChainTransferDto dto) => dto.swap != null;

/// A send. A swap ([isSideshiftSwapDto]) has no network nor coin: read it
/// with [sideshiftSwapTransferFromDto].
CrossChainTransfer crossChainTransferFromDto(CrossChainTransferDto dto) =>
    CrossChainTransfer(
      id: dto.id,
      network: crossChainNetworkFromDto(
        dto.network ?? (throw StateError('a swap is no send')),
      ),
      coin: crossChainCoinFromDto(dto.coin ?? StableCoinDto.usdt),
      phase: crossChainPhaseFromDto(dto.phase),
      status: dto.status,
      fixedRate: dto.fixedRate,
      createdAt: _time(dto.createdAtMs),
      updatedAt: _time(dto.updatedAtMs),
      expiresAt: dto.expiresAtMs == null ? null : _time(dto.expiresAtMs!),
      depositAddress: dto.depositAddress,
      depositMemo: dto.depositMemo,
      depositMin: dto.depositMin,
      depositMax: dto.depositMax,
      depositAmount: dto.depositAmount,
      settleAmount: dto.settleAmount,
      rate: dto.rate,
      networkFee: dto.networkFee,
      amountUnits: dto.amountUnits == null ? null : _int(dto.amountUnits!),
      counterpartyAddress: dto.counterpartyAddress,
      refundAddress: dto.refundAddress,
      fundingTxid: dto.fundingTxid,
      depositHash: dto.depositHash,
      settleHash: dto.settleHash,
      issue: dto.issue,
      isTerminal: dto.isTerminal,
    );

/// Maps an error of a bridge call to a [CrossChainFailure].
///
/// The code comes from the `sideshift <code>` prefix of the core message.
/// A message without that prefix falls back on the [CoreError] kind for a
/// session, connection or time problem. The message stays in
/// [CrossChainFailure.rawMessage], for the logs only.
///
/// With [funding], the call may have created a transfer and paid it: a
/// timeout without a code, of the core or of Dart, then reads as
/// [CrossChainErrorCode.outcomeUnknown], never as a failure that can be
/// tried again. A wait for the Liquid spend lock that ran out sent nothing.
CrossChainFailure crossChainFailureFrom(Object error, {bool funding = false}) {
  if (error is CrossChainFailure) return error;
  if (error is LiquidSpendLockTimeout) {
    return CrossChainFailure(
      CrossChainErrorCode.timeout,
      rawMessage: error.diagnostic,
    );
  }
  if (error is TimeoutException) {
    return CrossChainFailure(
      funding
          ? CrossChainErrorCode.outcomeUnknown
          : CrossChainErrorCode.timeout,
      rawMessage: error.toString(),
    );
  }
  if (error is CoreError) {
    final text = error.message;
    if (_hasCoreCode(text)) {
      return CrossChainFailure(
        CrossChainErrorCode.fromCoreMessage(text),
        rawMessage: text,
      );
    }
    final code = switch (error.kind) {
      CoreErrorKind.session => CrossChainErrorCode.session,
      CoreErrorKind.network => CrossChainErrorCode.network,
      CoreErrorKind.timeout =>
        funding
            ? CrossChainErrorCode.outcomeUnknown
            : CrossChainErrorCode.timeout,
      CoreErrorKind.submissionUnknown => CrossChainErrorCode.outcomeUnknown,
      CoreErrorKind.feeLimitExceeded => CrossChainErrorCode.feeLimitExceeded,
      _ => CrossChainErrorCode.unexpected,
    };
    return CrossChainFailure(code, rawMessage: text);
  }
  return CrossChainFailure(
    CrossChainErrorCode.unexpected,
    rawMessage: error.toString(),
  );
}

/// True when [message] starts with `sideshift <code>`.
bool _hasCoreCode(String message) =>
    RegExp(r'^sideshift [a-z_]+(?::|$)').hasMatch(message);

/// A `u64` of the bridge as an `int`. Amounts, fees and times fit: the
/// largest USDT amount in base units is far below 2⁶³.
SwapAssetDto sideshiftSwapAssetToDto(Asset asset) => switch (asset) {
  Asset.btc => SwapAssetDto.btc,
  Asset.usdt => SwapAssetDto.usdt,
  Asset.depix => SwapAssetDto.depix,
  Asset.lbtc => throw ArgumentError('L-BTC is no SideShift swap asset'),
};

Asset sideshiftSwapAssetFromDto(SwapAssetDto dto) => switch (dto) {
  SwapAssetDto.btc => Asset.btc,
  SwapAssetDto.usdt => Asset.usdt,
  SwapAssetDto.depix => Asset.depix,
};

SwapPairDto sideshiftSwapPairToDto(SideshiftSwapPair pair) => SwapPairDto(
  from: sideshiftSwapAssetToDto(pair.from),
  to: sideshiftSwapAssetToDto(pair.to),
);

/// The pair of a DTO. The core sends the four pairs only.
SideshiftSwapPair sideshiftSwapPairFromDto(SwapPairDto dto) {
  final from = sideshiftSwapAssetFromDto(dto.from);
  final to = sideshiftSwapAssetFromDto(dto.to);
  return SideshiftSwapPair.of(from, to) ??
      (throw StateError('not a swap pair: ${from.name} -> ${to.name}'));
}

SideshiftSwapLimits sideshiftSwapLimitsFromDto(SwapLimitsDto dto) =>
    SideshiftSwapLimits(
      minUnits: _int(dto.minUnits),
      maxUnits: _int(dto.maxUnits),
      rate: dto.rate,
    );

SideshiftSwapQuote sideshiftSwapQuoteFromDto(SwapQuoteDto dto) =>
    SideshiftSwapQuote(
      quoteId: dto.quoteId,
      pair: sideshiftSwapPairFromDto(dto.pair),
      depositUnits: _int(dto.depositUnits),
      settleUnits: _int(dto.settleUnits),
      rate: dto.rate,
      expiresAt: _time(dto.expiresAtMs),
      networkFeeSat: _int(dto.networkFeeSat),
      assetFeeUnits: switch (dto.assetFeeUnits) {
        final fee? => _int(fee),
        null => null,
      },
      feeRateSatPerVByte: switch (dto.feeRateSatPerVbyte) {
        final rate? => _int(rate),
        null => null,
      },
    );

SwapOrderDto sideshiftSwapOrderToDto(SideshiftSwapOrder order) {
  final quote = order.quote;
  return SwapOrderDto(
    quoteId: quote.quoteId,
    pair: sideshiftSwapPairToDto(quote.pair),
    depositUnits: BigInt.from(quote.depositUnits),
    settleUnits: BigInt.from(quote.settleUnits),
    feeRateSatPerVbyte: switch (quote.feeRateSatPerVByte) {
      final rate? => BigInt.from(rate),
      null => null,
    },
    maxNetworkFeeSat: BigInt.from(order.maxNetworkFeeSat),
    maxAssetFeeUnits: BigInt.from(order.maxAssetFeeUnits),
  );
}

/// A swap ([isSideshiftSwapDto]).
SideshiftSwapTransfer sideshiftSwapTransferFromDto(CrossChainTransferDto dto) =>
    SideshiftSwapTransfer(
      id: dto.id,
      pair: sideshiftSwapPairFromDto(
        dto.swap ?? (throw StateError('a send is no swap')),
      ),
      phase: crossChainPhaseFromDto(dto.phase),
      status: dto.status,
      createdAt: _time(dto.createdAtMs),
      updatedAt: _time(dto.updatedAtMs),
      expiresAt: dto.expiresAtMs == null ? null : _time(dto.expiresAtMs!),
      depositAddress: dto.depositAddress,
      depositAmount: dto.depositAmount,
      settleAmount: dto.settleAmount,
      rate: dto.rate,
      depositUnits: dto.amountUnits == null ? null : _int(dto.amountUnits!),
      settleAddress: dto.counterpartyAddress,
      refundAddress: dto.refundAddress,
      fundingTxid: dto.fundingTxid,
      depositHash: dto.depositHash,
      settleHash: dto.settleHash,
      issue: dto.issue,
      isTerminal: dto.isTerminal,
    );

SideshiftSwapResult sideshiftSwapResultFromDto(SwapExecutionDto dto) =>
    SideshiftSwapResult(
      transfer: sideshiftSwapTransferFromDto(dto.transfer),
      txid: dto.txid,
      outcomeUnknown: dto.outcomeUnknown,
      networkFeeSat: _int(dto.networkFeeSat),
      assetFeeUnits: switch (dto.assetFeeUnits) {
        final fee? => _int(fee),
        null => null,
      },
    );

int _int(BigInt value) => value.toInt();

DateTime _time(BigInt ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true);
