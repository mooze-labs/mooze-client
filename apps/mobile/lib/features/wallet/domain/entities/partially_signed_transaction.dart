import 'dart:math';

import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// A transaction built for review. The review screens, the success screen
/// and the stored record read only these fields, never the live send form,
/// so what the user reviews is what is signed.
sealed class PartiallySignedTransaction {
  String get destination;
  Asset get asset;
  Blockchain get blockchain;
  bool get drain;

  /// What the recipient receives, in base units (sats, or 10⁻⁸ of a token).
  /// For a drain it is the balance left after the network fee when the fee
  /// is paid in the same asset.
  BigInt get satoshi;
  BigInt get networkFees;
}

class PreparedStablecoinTransaction implements PartiallySignedTransaction {
  @override
  final String destination;
  @override
  final Asset asset;
  @override
  final Blockchain blockchain = Blockchain.liquid;
  @override
  final BigInt networkFees;
  @override
  final bool drain;

  final double amount;
  @override
  BigInt get satoshi {
    final amountString = amount.toStringAsFixed(8);
    final amountDouble = double.parse(amountString);
    return BigInt.from((amountDouble * pow(10, 8)).round());
  }

  PreparedStablecoinTransaction({
    required this.destination,
    required this.asset,
    required this.amount,
    required this.networkFees,
    required this.drain,
  });
}

class PreparedLayer2BitcoinTransaction implements PartiallySignedTransaction {
  @override
  final String destination;
  @override
  final BigInt networkFees;
  @override
  final Blockchain blockchain;
  @override
  Asset get asset => Asset.lbtc;
  @override
  final bool drain;

  final BigInt amount;
  @override
  BigInt get satoshi => amount;

  PreparedLayer2BitcoinTransaction({
    required this.destination,
    required this.amount,
    required this.networkFees,
    required this.blockchain,
    required this.drain,
  });
}

class PreparedOnchainBitcoinTransaction implements PartiallySignedTransaction {
  @override
  final String destination;
  @override
  final BigInt networkFees;
  @override
  final Blockchain blockchain = Blockchain.bitcoin;
  @override
  Asset get asset => Asset.btc;
  @override
  final bool drain;
  final BigInt? claimFeesSat;
  final double? feeRateSatPerVByte;

  final BigInt amount;
  @override
  BigInt get satoshi => amount;

  PreparedOnchainBitcoinTransaction({
    required this.destination,
    required this.amount,
    required this.networkFees,
    required this.drain,
    this.claimFeesSat,
    this.feeRateSatPerVByte,
  });
}
