import 'package:fpdart/fpdart.dart';

import 'qr_validation_service.dart';

/// Schemes of the payment requests the send flow pays, in lowercase.
const List<String> paymentUriSchemes = ['bitcoin', 'liquidnetwork', 'liquid'];

/// Human-readable parts of Bitcoin bech32 and bech32m addresses.
const Set<String> bitcoinBech32Hrps = {'bc', 'tb', 'bcrt'};

/// Human-readable parts of Liquid bech32, bech32m and blech32 addresses.
const Set<String> liquidBech32Hrps = {'lq', 'ex', 'el', 'ert', 'tlq', 'tex'};

final RegExp _scheme = RegExp(r'^([A-Za-z][A-Za-z0-9+.\-]*):');

/// A lowercase bech32 address with a known HRP: the `1` separator, then
/// data in the bech32 alphabet, which has no `1`, `b`, `i` or `o`.
final RegExp _bech32 = RegExp(
  '^(${[...bitcoinBech32Hrps, ...liquidBech32Hrps].join('|')})'
  r'1[02-9ac-hj-np-z]+$',
);

/// [input] in the one form every reader of the send flow parses.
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
/// trimmed and otherwise as it was, for the validation to judge.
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
