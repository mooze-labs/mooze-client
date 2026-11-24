import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A call that writes a log line: the app logger (also through its
/// `caught` extension), the structured logger (also read from its provider,
/// or through `?.`), the log sinks of the Pix calls, `debugPrint` and the
/// boot tracer. The structured records reach the app logger's file and
/// database too.
final _logCall = RegExp(
  r'(?<![\w.$])(?:(?:_?log|_?logger|AppLoggerService\(\)|'
  r'ref\s*\.\s*read\(\s*(?:appLoggerProvider|loggerProvider)\s*\))\s*\??\.\s*'
  r'(?:debug|info|warning|warn|error|critical|caught)|_?log|debugPrint|'
  r'BootTracer\.mark)\s*\(',
);

/// Names of the values that tell what a user owns, pays or receives, and
/// where.
final _financialName = RegExp(
  r'amount|destination|address|txid|tx_id|txhash|satoshi|\btx\.id\b|'
  r'transactionid',
  caseSensitive: false,
);

/// A label in the text of a message next to the value it names: `amount: $x`
/// or `${x} sats`. `\u0000` marks where a value is interpolated. A fee rate
/// (`sat/vB`) is not an amount.
final _financialLabel = RegExp(
  r'(?:amount|destination|address|txid|sats?)\s*[:=]?\s*\u0000|'
  r'\u0000\s*sats?\b(?!\s*/)',
  caseSensitive: false,
);

/// A count or a presence check tells nothing about the value itself:
/// `address.length`, `amount != null`, `destination.isEmpty`.
final _countOrPresence = RegExp(
  r'^[\w.?!]+(?:\.(?:length|isEmpty|isNotEmpty)(?:\s*\?\?\s*\w+)?|'
  r'\s*[!=]=\s*null)$',
);

/// What one log call writes: the interpolated values, the plain code of its
/// arguments, the keys of its fields and the text of its literals.
class _LogCall {
  final values = <String>[];
  final keys = <String>[];
  final literals = <String>[];

  /// Why this call leaks financial data; empty when it does not.
  List<String> get leaks => [
    for (final v in values)
      if (_financialName.hasMatch(v) && !_countOrPresence.hasMatch(v.trim()))
        'value `$v`',
    for (final k in keys)
      if (_financialName.hasMatch(k)) 'field `$k`',
    for (final l in literals)
      if (_financialLabel.hasMatch(l))
        'label `${l.replaceAll('\u0000', r'$…')}`',
  ];
}

/// Reads the arguments of the call whose `(` is at [open] in [source].
_LogCall _readCall(String source, int open) {
  final reader = _Reader(source, open);
  final call = _LogCall();
  final code = StringBuffer();
  var depth = 0;
  while (reader.i < source.length) {
    final c = source[reader.i];
    if (reader.atComment) {
      reader.skipComment();
      continue;
    }
    if (c == "'" || c == '"') {
      final literal = reader.readString(call.values);
      call.literals.add(literal);
      if (reader.nextNonSpace == ':') call.keys.add(literal);
      continue;
    }
    if (c == '(' || c == '[' || c == '{') depth++;
    if (c == ')' || c == ']' || c == '}') depth--;
    reader.i++;
    if (depth == 0) break;
    code.write(c);
  }
  // Plain code of the arguments: names passed as values or fields.
  call.values.addAll(
    RegExp(r'[A-Za-z_][\w.]*').allMatches(code.toString()).map((m) => m[0]!),
  );
  return call;
}

class _Reader {
  _Reader(this.s, this.i);

  final String s;
  int i;

  bool get atComment => s.startsWith('//', i) || s.startsWith('/*', i);

  void skipComment() {
    if (s.startsWith('//', i)) {
      final end = s.indexOf('\n', i);
      i = end < 0 ? s.length : end;
    } else {
      final end = s.indexOf('*/', i);
      i = end < 0 ? s.length : end + 2;
    }
  }

  String? get nextNonSpace {
    for (var j = i; j < s.length; j++) {
      if (s[j].trim().isNotEmpty) return s[j];
    }
    return null;
  }

  /// Reads the string literal at [i]. Interpolated expressions go to
  /// [values]; the text comes back with `\u0000` where each one was.
  String readString(List<String> values) {
    final raw = i > 0 && s[i - 1] == 'r';
    final quote = s[i];
    final delimiter = s.startsWith(quote * 3, i) ? quote * 3 : quote;
    i += delimiter.length;
    final text = StringBuffer();
    while (i < s.length && !s.startsWith(delimiter, i)) {
      final c = s[i];
      if (!raw && c == r'\') {
        text.write(s.substring(i, i + 2));
        i += 2;
        continue;
      }
      if (!raw && c == r'$' && i + 1 < s.length) {
        if (s[i + 1] == '{') {
          i += 2;
          values.add(_readExpression(values));
          text.write('\u0000');
          continue;
        }
        final name = RegExp(r'[A-Za-z_]\w*').matchAsPrefix(s, i + 1);
        if (name != null) {
          values.add(name[0]!);
          text.write('\u0000');
          i = name.end;
          continue;
        }
      }
      text.write(c);
      i++;
    }
    i += delimiter.length;
    return text.toString();
  }

  /// Reads an interpolated expression up to its closing `}`.
  String _readExpression(List<String> values) {
    final start = i;
    var depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (c == "'" || c == '"') {
        readString(values);
        continue;
      }
      if (c == '{') depth++;
      if (c == '}') {
        if (depth == 0) break;
        depth--;
      }
      i++;
    }
    final expression = s.substring(start, i);
    i++;
    return expression;
  }
}

/// Every log call in [source].
Iterable<_LogCall> _logCalls(String source) sync* {
  for (final m in _logCall.allMatches(source)) {
    if (_inComment(source, m.start)) continue;
    yield _readCall(source, m.end - 1);
  }
}

bool _inComment(String source, int at) {
  final lineStart = source.lastIndexOf('\n', at) + 1;
  return source.substring(lineStart, at).trimLeft().startsWith('//');
}

Iterable<File> _libFiles() => Directory('lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .where((f) => !f.path.endsWith('.g.dart'))
    .where((f) => !f.path.endsWith('.freezed.dart'))
    .where((f) => !f.path.contains('/l10n/generated/'));

int _lineOf(String source, int at) =>
    '\n'.allMatches(source.substring(0, at)).length + 1;

void main() {
  group('the log-call reader', () {
    List<String> leaks(String code) =>
        _logCalls(code).expand((c) => c.leaks).toList();

    test('flags an interpolated amount, destination, address or txid', () {
      expect(leaks(r"_log.info(_tag, 'sent $amount');"), isNotEmpty);
      expect(
        leaks(r"log.debug('to ${destination.substring(0, 6)}');"),
        isNotEmpty,
      );
      expect(leaks(r"_logger.warning('t', 'at ${tx.address}');"), isNotEmpty);
      expect(leaks(r"debugPrint('broadcast $txid');"), isNotEmpty);
      expect(leaks(r"_log('request amount=$cents');"), isNotEmpty);
    });

    test('flags a financial field of a structured record', () {
      expect(
        leaks("logger.info('send.ok', {'amount_sat': sats, 'chain': c});"),
        isNotEmpty,
      );
      expect(leaks("_logger.debug('drop', {'id': tx.id});"), isNotEmpty);
    });

    test('reads an error logged through the caught extension', () {
      expect(
        leaks(r"_log.caught(_tag, 'send to $destination failed', e);"),
        isNotEmpty,
      );
      expect(
        leaks(
          "AppLoggerService().caught(_tag, 'not saved', e, stackTrace: st);",
        ),
        isEmpty,
      );
    });

    test('reads a logger called through ?. or read from its provider', () {
      expect(
        leaks("logger?.warn('import.failed', {'address': a});"),
        isNotEmpty,
      );
      expect(
        leaks("ref.read(loggerProvider).warn('delete.partial', {'txid': t});"),
        isNotEmpty,
      );
      expect(
        leaks(
          "ref\n  .read(appLoggerProvider)\n"
          r"  .info('Home', 'sent ${tx.amount}');",
        ),
        isNotEmpty,
      );
    });

    test('flags a value labelled as an amount', () {
      expect(leaks(r"_log.info(_tag, 'paid ${psbt.value} sats');"), isNotEmpty);
      expect(leaks(r"_log.info(_tag, 'amount: ${q.base}');"), isNotEmpty);
    });

    test('lets the chain, the asset ticker and counts through', () {
      expect(
        leaks(
          r"_log.info(_tag, 'sent ${psbt.asset.ticker} on "
          r"${psbt.blockchain.name}, ${txs.length} txs');",
        ),
        isEmpty,
      );
      expect(
        leaks("logger.info('sync.end', {'fetched': n, 'chain': c.name});"),
        isEmpty,
      );
    });

    test('reads across nested strings, parentheses and comments', () {
      expect(
        leaks(
          "_log.warning(\n"
          "  _tag, // the address is never logged\n"
          r"  'state ${x ? 'a (b)' : 'c'}, ${f(g(1))}',"
          "\n);",
        ),
        isEmpty,
      );
      expect(
        leaks(r"_log.warning(_tag, 'x ${y ?? 'z'} ${w.amount}');"),
        isNotEmpty,
      );
    });
  });

  test('no log call writes an amount, a destination, an address or a txid', () {
    final offenders = <String>[];
    var calls = 0;
    for (final file in _libFiles()) {
      final source = file.readAsStringSync();
      for (final m in _logCall.allMatches(source)) {
        if (_inComment(source, m.start)) continue;
        calls++;
        final leaks = _readCall(source, m.end - 1).leaks;
        if (leaks.isNotEmpty) {
          offenders.add(
            '${file.path}:${_lineOf(source, m.start)}: ${leaks.join(', ')}',
          );
        }
      }
    }

    // A reader that finds nothing would pass for the wrong reason.
    expect(calls, greaterThan(300));
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('no print call in lib but the console sink, marked as such', () {
    final print = RegExp(r'(?<![\w.$])print\s*\(');
    final offenders = <String>[];
    for (final file in _libFiles()) {
      final lines = file.readAsLinesSync();
      for (var n = 0; n < lines.length; n++) {
        final line = lines[n];
        final code = line.split('//').first;
        if (!print.hasMatch(code)) continue;
        final marked = n > 0 && lines[n - 1].trim() == '// ignore: avoid_print';
        final sink = file.path.endsWith(
          'shared/logging/structured_logger.dart',
        );
        if (!(marked && sink)) offenders.add('${file.path}:${n + 1}: $line');
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
