import 'dart:convert';

import 'package:bip39_mnemonic/bip39_mnemonic.dart';

/// Redaction of the support export (`AppLoggerService.exportLogs`).
///
/// New log lines carry no amount, address or txid. Lines written by older
/// versions, error texts and the financial JSON may, so the export filters
/// them on the way out: addresses are always shortened, amounts are left out
/// unless the user opts in.
///
/// Text the app does not write itself, such as an uncaught error, goes
/// through [redactUntrustedText] before it is kept at all.

/// [address] shortened to its first 6 and last 4 characters: enough for
/// support to match it against the user's own screen, not enough to look it
/// up on a block explorer.
String redactAddress(String address) {
  if (address.length <= 10) return address;
  return '${address.substring(0, 6)}…${address.substring(address.length - 4)}';
}

/// Bech32 and blech32 addresses of Bitcoin and Liquid, all networks.
final _segwitAddress = RegExp(
  r'\b(?:bc|tb|bcrt|lq|tlq|ex|tex|el|ert)1[02-9ac-hj-np-z]{20,}\b',
  caseSensitive: false,
);

/// Base58 addresses: Bitcoin legacy and P2SH, Liquid (confidential or not).
/// A hex string, such as a txid, is left alone, and so is a long name
/// without digits, such as a class in a stack trace.
final _base58Address = RegExp(
  r'\b(?![0-9a-fA-F]+\b)(?=[1-9A-HJ-NP-Za-km-z]*[1-9])'
  r'[123mnGHQV][1-9A-HJ-NP-Za-km-z]{25,}\b',
);

/// Base58 addresses of the networks of cross-chain transfers: TRON (`T…`,
/// 34 characters) and Solana (32 to 44). Like [_base58Address], a run
/// without a digit, or of hex only, is left alone.
final _otherChainAddress = RegExp(
  r'\b(?![0-9a-fA-F]+\b)(?=[1-9A-HJ-NP-Za-km-z]*[1-9])'
  r'[1-9A-HJ-NP-Za-km-z]{32,44}\b',
);

/// A number of sats, or a number labelled as an amount, balance or total.
final _satsAmount = RegExp(
  r'\b\d+(?:[.,_]\d+)*\s*sats?\b',
  caseSensitive: false,
);
final _labelledAmount = RegExp(
  r'\b((?:amount|balance|total)\w*\s*[:=]\s*)-?\d+(?:[.,_]\d+)*',
  caseSensitive: false,
);

/// [text] with every address in it shortened, and without amounts unless
/// [includeAmounts].
String redactLogText(String text, {required bool includeAmounts}) {
  var out = text
      .replaceAllMapped(_segwitAddress, (m) => redactAddress(m[0]!))
      .replaceAllMapped(_base58Address, (m) => redactAddress(m[0]!))
      .replaceAllMapped(_otherChainAddress, (m) => redactAddress(m[0]!));
  if (!includeAmounts) {
    out = out
        .replaceAllMapped(_satsAmount, (_) => '[amount hidden]')
        .replaceAllMapped(_labelledAmount, (m) => '${m[1]}[hidden]');
  }
  return out;
}

/// Hex of 20 bytes or more: a txid, a key, a script or a hash of one.
final _longHex = RegExp(r'(?<![0-9a-fA-F])[0-9a-fA-F]{40,}(?![0-9a-fA-F])');

/// An extended key (xprv, tpub, zpub…) and a WIF private key.
final _extendedKey = RegExp(r'\b[a-zA-Z]p(?:rv|ub)[1-9A-HJ-NP-Za-km-z]{60,}\b');
final _wifKey = RegExp(r'\b[59KLc][1-9A-HJ-NP-Za-km-z]{50,51}\b');

/// An amount with its unit, or in reais.
final _unitAmount = RegExp(
  r'(?:R\$\s*\d+(?:[.,]\d+)*)|'
  r'\b\d+(?:[.,]\d+)*\s*(?:L-?BTC|BTC|USDT|DePix|BRL)\b',
  caseSensitive: false,
);

/// An amount, balance, total or fee in a JSON text or a map printed by
/// Dart: `"amount": 1500`, `{fee_sat: 120}`.
final _fieldAmount = RegExp(
  r'''\b((?:amount|balance|total|fee)\w*["']?\s*[:=]\s*["']?)-?\d+(?:[.,_]\d+)*''',
  caseSensitive: false,
);

/// A word and what follows it up to the next word.
final _word = RegExp(r'([A-Za-z]+)([^A-Za-z]*)');

/// What may split the words of a phrase: spaces, commas, quotes, brackets,
/// and the number of a numbered list. Not the end of a sentence.
final _phraseGap = RegExp(r'''^[\s,;"'\[\]()]*(?:\d+[.)]?[\s,;"'\[\]()]*)?$''');

/// Runs of this many words of the BIP39 list hide as a recovery phrase.
/// English error texts rarely chain more than 4; a phrase has 12 or 24.
const _phraseRun = 5;

final _bip39Words = Language.english.list.toSet();

/// [text] without what an error raised outside the app's own log lines may
/// carry: no amount, no txid or other long hex, no key, no run of recovery
/// phrase words, and every address shortened as in [redactLogText].
///
/// For uncaught errors and the error objects of the structured records,
/// whose text the app does not write itself. Kept on the device, they reach
/// support only through an export.
String redactUntrustedText(String text) {
  final out = _hidePhraseWords(text)
      .replaceAll(_extendedKey, '[key hidden]')
      .replaceAll(_wifKey, '[key hidden]')
      .replaceAll(_longHex, '[hex hidden]')
      .replaceAll(_unitAmount, '[amount hidden]')
      .replaceAllMapped(_fieldAmount, (m) => '${m[1]}[hidden]');
  return redactLogText(out, includeAmounts: false);
}

/// [text] with every run of [_phraseRun] or more BIP39 words replaced.
String _hidePhraseWords(String text) {
  final out = StringBuffer();
  var copied = 0;
  // The words of the current run, as [start, end) offsets in [text].
  final run = <(int, int)>[];

  void closeRun() {
    if (run.length >= _phraseRun) {
      out
        ..write(text.substring(copied, run.first.$1))
        ..write('[words hidden]');
      copied = run.last.$2;
    }
    run.clear();
  }

  for (final m in _word.allMatches(text)) {
    final word = m[1]!;
    if (!_bip39Words.contains(word.toLowerCase())) {
      closeRun();
      continue;
    }
    run.add((m.start, m.start + word.length));
    if (!_phraseGap.hasMatch(m[2]!)) closeRun();
  }
  closeRun();
  out.write(text.substring(copied));
  return out.toString();
}

/// Whether a JSON key names an address or an amount.
bool _isAddressKey(String key) => key.toLowerCase().contains('address');
bool _isAmountKey(String key) {
  final k = key.toLowerCase();
  return k.contains('amount') ||
      k.contains('balance') ||
      k == 'fee' ||
      k.startsWith('fee_') ||
      k.startsWith('feesat') ||
      k.endsWith('sat') ||
      k.endsWith('sats');
}

/// [json] (a decoded JSON value) with every address shortened and, unless
/// [includeAmounts], every amount left out.
Object? redactJson(Object? json, {required bool includeAmounts}) {
  if (json is Map) {
    return {
      for (final entry in json.entries)
        if (includeAmounts || !_isAmountKey('${entry.key}'))
          '${entry.key}': _isAddressKey('${entry.key}') && entry.value is String
              ? redactAddress(entry.value as String)
              : redactJson(entry.value, includeAmounts: includeAmounts),
    };
  }
  if (json is List) {
    return [
      for (final v in json) redactJson(v, includeAmounts: includeAmounts),
    ];
  }
  if (json is String) {
    return redactLogText(json, includeAmounts: includeAmounts);
  }
  return json;
}

/// The `metadata` column of an audit row, a JSON string, redacted like
/// [redactJson]. Text that is not JSON is redacted as a log line.
String redactMetadata(String metadata, {required bool includeAmounts}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(metadata);
  } on FormatException {
    return redactLogText(metadata, includeAmounts: includeAmounts);
  }
  return jsonEncode(redactJson(decoded, includeAmounts: includeAmounts));
}
