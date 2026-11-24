import 'package:fpdart/fpdart.dart';

import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// Why the send flow refuses a payment input. Stable codes, decoupled from
/// the copy the user sees.
enum QrValidationErrorCode {
  empty,
  unrecognized,
  liquidInvalid,
  liquidFormatError,
  bitcoinInvalid,
  bitcoinFormatError,

  /// Lightning: an invoice, an offer, LNURL or a `lightning:` link. The
  /// wallet pays on-chain only. A bare `user@domain` is not read as
  /// Lightning: it reads as an e-mail, and gets [unrecognized] like any
  /// other text that is no address.
  lightningUnsupported,

  /// The request names an asset Mooze does not support.
  unsupportedAsset,

  /// The amount of the request is not a plain positive decimal with at most
  /// eight decimals.
  invalidAmount,

  /// The request has a `req-` parameter. BIP21 makes such a parameter a
  /// condition of the payment, and Mooze supports none.
  unsupportedRequirement,
}

/// The chain a payment request pays on.
enum PaymentNetwork {
  bitcoin,
  liquid;

  /// The coin of the chain: what a request that names no asset pays.
  Asset get coin => this == bitcoin ? Asset.btc : Asset.lbtc;
}

/// A payment input (scanned, pasted, typed or opened as a link) as the send
/// flow reads it. [parsePaymentRequest] is the only reader of one.
sealed class ParsedPaymentRequest {
  const ParsedPaymentRequest();
}

/// A destination the wallet can pay, and what the request asks for.
final class ValidPaymentRequest extends ParsedPaymentRequest {
  const ValidPaymentRequest({
    required this.canonical,
    required this.address,
    required this.network,
    required this.hasParameters,
    this.asset,
    this.amount,
    this.label,
    this.message,
  });

  /// The whole input in its canonical form ([normalizePaymentInput]): what
  /// the send form keeps.
  final String canonical;

  /// The address paid: no scheme, no query, in its canonical case.
  final String address;

  final PaymentNetwork network;

  /// Whether the input has a query (`?amount=…`, `?label=…`).
  final bool hasParameters;

  /// The asset the request names with `assetid`; null when it names none.
  final Asset? asset;

  /// The amount asked for, in base units; null when it asks for none.
  final BigInt? amount;

  final String? label;
  final String? message;

  /// The asset to select for this request: the one it names, else the coin
  /// of its network when it has parameters. A bare address asks for none,
  /// so a token the user picked stays selected.
  Asset? get requestedAsset => asset ?? (hasParameters ? network.coin : null);
}

/// An input the send flow refuses, and why.
final class InvalidPaymentRequest extends ParsedPaymentRequest {
  const InvalidPaymentRequest(this.error, {this.entered = ''});

  final QrValidationErrorCode error;

  /// The destination as it was entered: trimmed, without a payment scheme
  /// or query, in its own case. The form shows it while it is refused.
  final String entered;
}

/// Schemes of the payment requests the send flow pays, in lowercase.
const List<String> paymentUriSchemes = ['bitcoin', 'liquidnetwork', 'liquid'];

/// Human-readable parts of Bitcoin bech32 and bech32m addresses.
const Set<String> bitcoinBech32Hrps = {'bc', 'tb', 'bcrt'};

/// Human-readable parts of Liquid bech32, bech32m and blech32 addresses.
const Set<String> liquidBech32Hrps = {'lq', 'ex', 'el', 'ert', 'tlq', 'tex'};

/// The HRPs of the addresses the wallet can pay on each network: Bitcoin
/// segwit, and confidential (blech32) Liquid. A Liquid send blinds its
/// outputs, so the core refuses an unconfidential address (`ex1`, `tex1`,
/// `ert1`).
const Map<AppNetwork, Set<String>> _payableHrps = {
  AppNetwork.mainnet: {'bc', 'lq'},
  AppNetwork.testnet: {'tb', 'tlq'},
  AppNetwork.regtest: {'bcrt', 'el'},
};

/// First characters of the base58 addresses the wallet can pay on each
/// network: Bitcoin P2PKH and P2SH, and confidential Liquid P2SH and P2PKH.
const Map<AppNetwork, Map<PaymentNetwork, List<String>>> _payableBase58 = {
  AppNetwork.mainnet: {
    PaymentNetwork.bitcoin: ['1', '3'],
    PaymentNetwork.liquid: ['VJL', 'VT'],
  },
  AppNetwork.testnet: {
    PaymentNetwork.bitcoin: ['m', 'n', '2'],
    PaymentNetwork.liquid: ['vjT', 'vjU', 'vtS'],
  },
  AppNetwork.regtest: {
    PaymentNetwork.bitcoin: ['m', 'n', '2'],
    PaymentNetwork.liquid: ['Azp', 'CTE'],
  },
};

/// First characters of unconfidential Liquid base58 addresses (P2PKH and
/// P2SH of every network): Liquid, but not payable.
const List<String> _unconfidentialLiquidBase58 = [
  'P',
  'Q',
  'G',
  'H',
  'F',
  '8',
  '9',
  'X',
];

/// Starts of Lightning payment inputs: a `lightning:` link, LNURL (bech32,
/// LUD-17 schemes, LNURL-auth), BOLT11 invoices of every network, and
/// BOLT12 offers, invoices and invoice requests.
const List<String> _lightningPrefixes = [
  'lightning:',
  'lnurl',
  'keyauth:',
  'lnbc',
  'lntb',
  'lnsb',
  'lno1',
  'lni1',
  'lnr1',
];

final RegExp _scheme = RegExp(r'^([A-Za-z][A-Za-z0-9+.\-]*):');

/// A lowercase bech32 address with a known HRP: the `1` separator, then
/// data in the bech32 alphabet, which has no `1`, `b`, `i` or `o`.
final RegExp _bech32 = RegExp(
  '^(${[...bitcoinBech32Hrps, ...liquidBech32Hrps].join('|')})'
  r'1[02-9ac-hj-np-z]+$',
);

/// A bech32 address long enough to hold its six-character checksum.
final RegExp _bech32Shape = RegExp(r'^[a-z]+1[02-9ac-hj-np-z]{6,}$');

/// Text in the base58 alphabet (no `0`, `O`, `I` or `l`), as long as an
/// address: 25 characters for the shortest P2PKH, about 80 for a
/// confidential Liquid one.
final RegExp _base58Shape = RegExp(r'^[1-9A-HJ-NP-Za-km-z]{25,100}$');

/// Reads [input] for a wallet on [network]. Every reader of the send flow
/// (validation, the destination, its network, the asset and the amount)
/// goes through here.
///
/// The input is read in its canonical case ([normalizePaymentInput]). It is
/// valid when the wallet can pay its destination on [network]: a Bitcoin
/// address, or a confidential Liquid address, with a payment scheme that
/// agrees with it, if any. Its query is read strictly ([parsePaymentQuery]).
/// Lightning (an invoice, an offer, LNURL, a `lightning:` link) is refused
/// here, as soon as it is scanned or pasted, with its own error.
ParsedPaymentRequest parsePaymentRequest(
  String input, {
  required AppNetwork network,
}) {
  final text = input.trim();
  InvalidPaymentRequest invalid(QrValidationErrorCode error) =>
      InvalidPaymentRequest(error, entered: _entered(text));

  if (text.isEmpty) return invalid(QrValidationErrorCode.empty);
  if (_isLightning(text)) {
    return invalid(QrValidationErrorCode.lightningUnsupported);
  }

  final String canonical;
  switch (normalizePaymentInput(text)) {
    case Left(value: final code):
      return invalid(code);
    case Right(value: final value):
      canonical = value;
  }

  final schemeMatch = _scheme.firstMatch(canonical);
  final scheme = schemeMatch?.group(1);
  if (scheme != null && !paymentUriSchemes.contains(scheme)) {
    return invalid(QrValidationErrorCode.unrecognized);
  }
  final schemeNetwork = switch (scheme) {
    null => null,
    'bitcoin' => PaymentNetwork.bitcoin,
    _ => PaymentNetwork.liquid,
  };
  final rest = schemeMatch == null
      ? canonical
      : canonical.substring(schemeMatch.end);
  final queryStart = rest.indexOf('?');
  final address = queryStart < 0 ? rest : rest.substring(0, queryStart);
  final query = queryStart < 0 ? null : rest.substring(queryStart + 1);

  // `bitcoin:?lightning=lnbc…` is a Lightning payment with no address.
  if (_isLightning(address) ||
      (address.isEmpty && query != null && _asksForLightning(query))) {
    return invalid(QrValidationErrorCode.lightningUnsupported);
  }

  final found = _recognize(address, network);
  if (found == null ||
      !found.payable ||
      (schemeNetwork != null && schemeNetwork != found.network)) {
    return invalid(switch (schemeNetwork ?? found?.network) {
      PaymentNetwork.bitcoin => QrValidationErrorCode.bitcoinInvalid,
      PaymentNetwork.liquid => QrValidationErrorCode.liquidInvalid,
      null => QrValidationErrorCode.unrecognized,
    });
  }

  PaymentRequestQuery? parameters;
  if (query != null) {
    switch (parsePaymentQuery(
      query,
      liquid: found.network == PaymentNetwork.liquid,
    )) {
      case Left(value: final code):
        return invalid(code);
      case Right(value: final value):
        parameters = value;
    }
  }

  return ValidPaymentRequest(
    canonical: canonical,
    address: address,
    network: found.network,
    hasParameters: query != null,
    asset: parameters?.asset,
    amount: parameters?.amount,
    label: parameters?.label,
    message: parameters?.message,
  );
}

/// Whether [text] is a Lightning payment input, in any case.
///
/// A bare `user@domain` is left out: it is most often an e-mail typed in
/// the wrong field, and the Lightning message would only confuse it. It
/// gets the message of any input that is no address.
bool _isLightning(String text) {
  final lower = text.toLowerCase();
  return _lightningPrefixes.any(lower.startsWith);
}

/// Whether the query of a BIP21 request offers a Lightning payment
/// (`lightning=` for BOLT11, `lno=` for BOLT12). Keys are canonical, so in
/// lowercase.
bool _asksForLightning(String query) => query.split('&').any((pair) {
  final key = pair.split('=').first;
  return key == 'lightning' || key == 'lno';
});

/// The network of [address] (canonical case), and whether the wallet can
/// pay it on [network]; null when it is no address at all.
({PaymentNetwork network, bool payable})? _recognize(
  String address,
  AppNetwork network,
) {
  final lower = address.toLowerCase();
  for (final hrp in [...bitcoinBech32Hrps, ...liquidBech32Hrps]) {
    if (!lower.startsWith('${hrp}1')) continue;
    return (
      network: bitcoinBech32Hrps.contains(hrp)
          ? PaymentNetwork.bitcoin
          : PaymentNetwork.liquid,
      payable:
          _bech32Shape.hasMatch(address) &&
          _payableHrps[network]!.contains(hrp),
    );
  }

  if (!_base58Shape.hasMatch(address)) return null;
  for (final MapEntry(key: chain, value: prefixes)
      in _payableBase58[network]!.entries) {
    if (prefixes.any(address.startsWith)) {
      return (network: chain, payable: true);
    }
  }
  // An address of another network, or an unconfidential Liquid one.
  for (final other in AppNetwork.values) {
    for (final MapEntry(key: chain, value: prefixes)
        in _payableBase58[other]!.entries) {
      if (prefixes.any(address.startsWith)) {
        return (network: chain, payable: false);
      }
    }
  }
  if (_unconfidentialLiquidBase58.any(address.startsWith)) {
    return (network: PaymentNetwork.liquid, payable: false);
  }
  return null;
}

/// [text] without a payment scheme or query, in its own case.
String _entered(String text) {
  var rest = text;
  final scheme = _scheme.firstMatch(text);
  if (scheme != null &&
      paymentUriSchemes.contains(scheme.group(1)!.toLowerCase())) {
    rest = text.substring(scheme.end);
  }
  final query = rest.indexOf('?');
  return query < 0 ? rest : rest.substring(0, query);
}

/// [input] in the one form the parser reads.
///
/// QR codes in alphanumeric mode hold uppercase text, and BIP21 and BIP173
/// allow it, so case must never change what is paid:
/// - a payment scheme is lowercased (`BITCOIN:` → `bitcoin:`);
/// - query keys are lowercased; values keep their case (a label is the
///   payee's text);
/// - an all-uppercase bech32 address with a Bitcoin or Liquid HRP is
///   lowercased;
/// - a base58 address is never changed: its case is part of the address.
///
/// A bech32 address in mixed case is invalid (BIP173): it is refused, never
/// guessed. Anything else (Lightning, another scheme, free text) comes back
/// trimmed and otherwise as it was, for [parsePaymentRequest] to judge.
Either<QrValidationErrorCode, String> normalizePaymentInput(String input) {
  final text = input.trim();
  String? scheme;
  var rest = text;
  final schemeMatch = _scheme.firstMatch(text);
  if (schemeMatch != null) {
    scheme = schemeMatch.group(1)!.toLowerCase();
    if (!paymentUriSchemes.contains(scheme)) return right(text);
    rest = text.substring(schemeMatch.end);
  }

  final queryStart = rest.indexOf('?');
  var address = queryStart < 0 ? rest : rest.substring(0, queryStart);
  final query = queryStart < 0 ? null : rest.substring(queryStart + 1);

  final lower = address.toLowerCase();
  final hrp = _bech32.firstMatch(lower)?.group(1);
  if (hrp != null && address != lower) {
    if (address != address.toUpperCase()) {
      return left(
        liquidBech32Hrps.contains(hrp)
            ? QrValidationErrorCode.liquidInvalid
            : QrValidationErrorCode.bitcoinInvalid,
      );
    }
    address = lower;
  }

  final buffer = StringBuffer();
  if (scheme != null) buffer.write('$scheme:');
  buffer.write(address);
  if (query != null) buffer.write('?${_lowercaseKeys(query)}');
  return right(buffer.toString());
}

/// [query] with each key in lowercase and each value as it was.
String _lowercaseKeys(String query) => query
    .split('&')
    .map((pair) {
      final eq = pair.indexOf('=');
      if (eq < 0) return pair.toLowerCase();
      return '${pair.substring(0, eq).toLowerCase()}${pair.substring(eq)}';
    })
    .join('&');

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
/// Keys are case-insensitive and may appear once. A `req-` key is refused:
/// BIP21 makes it a condition of the payment, and Mooze supports none.
/// Other unknown keys are ignored (BIP21). `assetid` must be 64 hex digits
/// naming a Liquid asset Mooze supports; a `bitcoin:` request names none.
/// `amount` must be a plain positive decimal with at most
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

  if (params.keys.any((key) => key.startsWith('req-'))) {
    return left(QrValidationErrorCode.unsupportedRequirement);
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
