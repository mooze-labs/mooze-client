import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/shared/entities/asset.dart';

import 'qr_validation_service.dart';

/// Decimals of every asset Mooze supports (BTC, L-BTC, USDt, DePix).
const int paymentAmountPrecision = 8;

final RegExp _assetIdPattern = RegExp(r'^[0-9a-fA-F]{64}$');

/// What the query of a payment request (`bitcoin:`, `liquidnetwork:`) asks
/// for, once it passed [parsePaymentQuery].
class PaymentRequestQuery {
  const PaymentRequestQuery({
    this.asset,
    this.amount,
    this.label,
    this.message,
  });

  /// The asset the request names, or `null` when it names none (the native
  /// coin of the network).
  final Asset? asset;

  /// The amount, in base units of the asset.
  final BigInt? amount;
  final String? label;
  final String? message;
}

/// Reads the query of a payment request strictly.
///
/// Keys are case-insensitive and may appear once. `assetid` must be 64 hex
/// digits naming a Liquid asset Mooze supports; a `bitcoin:` request names
/// none. `amount` must be a plain positive decimal with at most
/// [paymentAmountPrecision] decimals. A request that fails is never applied,
/// so no amount or asset of it reaches the send form.
Either<QrValidationErrorCode, PaymentRequestQuery> parsePaymentQuery(
  String query, {
  required bool liquid,
}) {
  final formatError = liquid
      ? QrValidationErrorCode.liquidFormatError
      : QrValidationErrorCode.bitcoinFormatError;
  final params = <String, String>{};
  for (final pair in query.split('&')) {
    if (pair.isEmpty) continue;
    final eq = pair.indexOf('=');
    final String key;
    final String value;
    try {
      key = Uri.decodeQueryComponent(
        eq < 0 ? pair : pair.substring(0, eq),
      ).toLowerCase();
      value = eq < 0 ? '' : Uri.decodeQueryComponent(pair.substring(eq + 1));
    } on Object {
      return left(formatError);
    }
    // Two values for one key: which one the user meant is unknown.
    if (params.containsKey(key)) return left(formatError);
    params[key] = value;
  }

  Asset? asset;
  final assetId = params['assetid'];
  if (assetId != null) {
    if (!liquid || !_assetIdPattern.hasMatch(assetId)) {
      return left(QrValidationErrorCode.unsupportedAsset);
    }
    final known = Asset.tryFromId(assetId.toLowerCase());
    if (known == null || known == Asset.btc) {
      return left(QrValidationErrorCode.unsupportedAsset);
    }
    asset = known;
  }

  BigInt? amount;
  final amountText = params['amount'];
  if (amountText != null) {
    final parsed = parseDecimalAmount(amountText);
    if (parsed == null) return left(QrValidationErrorCode.invalidAmount);
    // Zero asks for no amount: the user types one.
    amount = parsed == BigInt.zero ? null : parsed;
  }

  return right(
    PaymentRequestQuery(
      asset: asset,
      amount: amount,
      label: params['label'],
      message: params['message'],
    ),
  );
}

/// [text], a plain decimal (`12`, `0.001`, `0`), in base units of an asset
/// with [precision] decimals; `null` for anything else (signs, exponents,
/// commas, spaces, too many decimals).
///
/// String arithmetic only: `0.29` is 28999999.999… in floating point.
BigInt? parseDecimalAmount(
  String text, {
  int precision = paymentAmountPrecision,
}) {
  final match = RegExp('^(\\d+)(?:\\.(\\d{1,$precision}))?\$').firstMatch(text);
  if (match == null) return null;
  final fraction = (match.group(2) ?? '').padRight(precision, '0');
  return BigInt.parse('${match.group(1)}$fraction');
}
