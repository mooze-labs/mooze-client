import 'dart:convert';

/// Redaction of the support export (`AppLoggerService.exportLogs`).
///
/// New log lines carry no amount, address or txid. Lines written by older
/// versions, error texts and the financial JSON may, so the export filters
/// them on the way out: addresses are always shortened, amounts are left out
/// unless the user opts in.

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
      .replaceAllMapped(_base58Address, (m) => redactAddress(m[0]!));
  if (!includeAmounts) {
    out = out
        .replaceAllMapped(_satsAmount, (_) => '[amount hidden]')
        .replaceAllMapped(_labelledAmount, (m) => '${m[1]}[hidden]');
  }
  return out;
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
