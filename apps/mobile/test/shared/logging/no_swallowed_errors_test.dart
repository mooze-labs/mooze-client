import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The folders where money moves or is recorded: sends, swaps, pegs, Pix,
/// the merchant mode, the core bridge, the spend lock, amounts, prices, the
/// PIN and the stores, and the app lifecycle and session that guard them.
const _moneyRoots = [
  'lib/features/wallet',
  'lib/features/swap',
  'lib/features/pix',
  'lib/features/merchant',
  'lib/infra/core',
  'lib/shared/concurrency',
  'lib/shared/formatters',
  'lib/shared/prices',
  'lib/shared/key_management',
  'lib/shared/storage',
  'lib/app/lifecycle',
  'lib/app/session',
];

/// Handlers that drop an error on purpose without a log, and why: the file,
/// a piece of the handler's code, and the reason. Empty: every handler on a
/// money path logs what it drops.
const List<({String file, String code, String reason})> _allowed = [];

/// A call that keeps a log line in release builds: the app logger, the
/// structured logger, or the [CaughtErrorLog] extension. `debugPrint` is no
/// log: release builds drop it.
final _persistedLog = RegExp(
  r'(?<![\w.$])(?:_?log|_?logger|AppLoggerService\(\)|'
  r'ref\s*\.\s*read\(\s*(?:appLoggerProvider|loggerProvider)\s*\))\s*\??\.\s*'
  r'(?:debug|info|warning|warn|error|critical|caught)\s*\(',
);

final _throws = RegExp(r'\b(?:throw|rethrow)\b');

/// `catch (e)`, `catch (e, st)`, `on T catch (e)`. Group 1: the `on` type.
final _catchClause = RegExp(
  r'(?:\bon\s+([A-Za-z_][\w<>?,.\s]*?)\s+)?\bcatch\s*\(\s*(\w+)\s*'
  r'(?:,\s*\w+\s*)?\)\s*\{',
);

/// `on T {` right after a `try` or another handler.
final _onClause = RegExp(r'\}\s*on\s+([A-Za-z_][\w<>?.]*)\s*\{');

/// `.catchError((e) {` or `.catchError((Object e, StackTrace st) =>`.
final _catchError = RegExp(r'\.catchError\s*\(\s*\(([^()]*)\)\s*(\{|=>)');

/// How a handler treats its error.
enum Verdict { handled, empty, swallowed }

/// One error handler found in a source.
class Handler {
  Handler(this.offset, this.kind, this.code, this.verdict);

  final int offset;
  final String kind;

  /// Its body, as code: comments and the text of strings blanked out.
  final String code;
  final Verdict verdict;
}

/// [s] with every comment and the plain text of every string literal turned
/// into spaces, at the same offsets. Interpolated expressions stay: `'$e'`
/// uses `e`.
String codeOnly(String s) {
  final out = StringBuffer();
  var i = 0;
  while (i < s.length) {
    if (s.startsWith('//', i)) {
      final end = s.indexOf('\n', i);
      final e = end < 0 ? s.length : end;
      out.write(' ' * (e - i));
      i = e;
      continue;
    }
    if (s.startsWith('/*', i)) {
      final end = s.indexOf('*/', i + 2);
      final e = end < 0 ? s.length : end + 2;
      out.write(_blank(s.substring(i, e)));
      i = e;
      continue;
    }
    final c = s[i];
    if (c == "'" || c == '"') {
      i = _string(s, i, out);
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

String _blank(String t) => t.replaceAll(RegExp(r'[^\n]'), ' ');

/// Writes the string literal at [i] to [out] with its text blanked, and
/// returns the offset after it.
int _string(String s, int i, StringBuffer out) {
  final raw = i > 0 && s[i - 1] == 'r';
  final quote = s[i];
  final delimiter = s.startsWith(quote * 3, i) ? quote * 3 : quote;
  out.write(delimiter);
  var j = i + delimiter.length;
  while (j < s.length) {
    if (s.startsWith(delimiter, j)) {
      out.write(delimiter);
      return j + delimiter.length;
    }
    final c = s[j];
    if (!raw && c == r'\' && j + 1 < s.length) {
      out.write('  ');
      j += 2;
      continue;
    }
    if (!raw && c == r'$' && j + 1 < s.length) {
      if (s[j + 1] == '{') {
        out.write(r'${');
        j = _interpolation(s, j + 2, out);
        continue;
      }
      final name = RegExp(r'[A-Za-z_]\w*').matchAsPrefix(s, j + 1);
      if (name != null) {
        out.write('\$${name[0]}');
        j = name.end;
        continue;
      }
    }
    out.write(c == '\n' ? '\n' : ' ');
    j++;
  }
  return j;
}

/// Writes the code of the interpolation that starts at [j], after `${`, and
/// returns the offset after its `}`.
int _interpolation(String s, int j, StringBuffer out) {
  var depth = 0;
  while (j < s.length) {
    final c = s[j];
    if (c == "'" || c == '"') {
      j = _string(s, j, out);
      continue;
    }
    if (c == '{') depth++;
    if (c == '}') {
      if (depth == 0) {
        out.write('}');
        return j + 1;
      }
      depth--;
    }
    out.write(c);
    j++;
  }
  return j;
}

/// The offset of the bracket that closes the one at [open] in [code].
int _closing(String code, int open) {
  final pairs = {'{': '}', '(': ')'};
  final close = pairs[code[open]]!;
  var depth = 0;
  for (var i = open; i < code.length; i++) {
    if (code[i] == code[open]) depth++;
    if (code[i] == close) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return code.length;
}

/// [code] without its `debugPrint(...)` calls.
String _withoutDebugPrints(String code) {
  var out = code;
  for (;;) {
    final at = out.indexOf('debugPrint(');
    if (at < 0) return out;
    final open = at + 'debugPrint'.length;
    final close = _closing(out, open);
    out = out.replaceRange(at, close + 1, '');
  }
}

/// How a catch-all treats [error] in [body]: it must log it, throw, or use
/// it, such as in a typed failure.
Verdict _judge(String body, String error) {
  if (body.trim().isEmpty) return Verdict.empty;
  if (_persistedLog.hasMatch(body) || _throws.hasMatch(body)) {
    return Verdict.handled;
  }
  if (error == '_') return Verdict.swallowed;
  final used = RegExp('(?<![\\w.])${RegExp.escape(error)}\\b');
  return used.hasMatch(_withoutDebugPrints(body))
      ? Verdict.handled
      : Verdict.swallowed;
}

/// Every error handler in [source].
List<Handler> handlers(String source) {
  final code = codeOnly(source);
  final found = <Handler>[];
  for (final m in _catchClause.allMatches(code)) {
    final open = m.end - 1;
    final body = code.substring(open + 1, _closing(code, open));
    final typed = m[1] != null;
    final verdict = typed
        ? (body.trim().isEmpty ? Verdict.empty : Verdict.handled)
        : _judge(body, m[2]!);
    found.add(
      Handler(m.start, typed ? 'on ${m[1]} catch' : 'catch', body, verdict),
    );
  }
  for (final m in _onClause.allMatches(code)) {
    final open = m.end - 1;
    final body = code.substring(open + 1, _closing(code, open));
    found.add(
      Handler(
        m.start + 1,
        'on ${m[1]}',
        body,
        body.trim().isEmpty ? Verdict.empty : Verdict.handled,
      ),
    );
  }
  for (final m in _catchError.allMatches(code)) {
    final params = m[1]!.split(',').first.trim().split(RegExp(r'\s+'));
    final error = params.isEmpty || params.last.isEmpty ? '_' : params.last;
    final String body;
    if (m[2] == '{') {
      final open = m.end - 1;
      body = code.substring(open + 1, _closing(code, open));
    } else {
      // An arrow handler: up to the parenthesis that closes catchError.
      final open = code.indexOf('(', m.start);
      body = code.substring(m.end, _closing(code, open));
    }
    found.add(Handler(m.start, 'catchError', body, _judge(body, error)));
  }
  found.sort((a, b) => a.offset.compareTo(b.offset));
  return found;
}

Iterable<File> _moneyFiles() sync* {
  for (final root in _moneyRoots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    yield* dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => !f.path.endsWith('.g.dart'))
        .where((f) => !f.path.endsWith('.freezed.dart'));
  }
}

int _lineOf(String source, int at) =>
    '\n'.allMatches(source.substring(0, at)).length + 1;

bool _isAllowed(String path, Handler h) =>
    _allowed.any((a) => path.endsWith(a.file) && h.code.contains(a.code));

void main() {
  group('the handler reader', () {
    List<Verdict> verdicts(String code) =>
        handlers(code).map((h) => h.verdict).toList();

    test('flags an empty handler, whatever it catches', () {
      expect(verdicts('try { a(); } catch (_) {}'), [Verdict.empty]);
      expect(verdicts('try { a(); } catch (e) { /* fine */ }'), [
        Verdict.empty,
      ]);
      expect(verdicts('try { a(); } on FormatException {\n  // later\n}'), [
        Verdict.empty,
      ]);
      expect(verdicts('try { a(); } on StateError catch (e) {}'), [
        Verdict.empty,
      ]);
      expect(verdicts('f().catchError((Object _) {});'), [Verdict.empty]);
      expect(verdicts('f().catchError((_) {\n  // ok\n});'), [Verdict.empty]);
    });

    test('flags a catch-all that drops its error without a log', () {
      expect(verdicts('try { a(); } catch (_) { return null; }'), [
        Verdict.swallowed,
      ]);
      expect(verdicts('try { a(); } catch (e) { return []; }'), [
        Verdict.swallowed,
      ]);
      expect(verdicts('f().catchError((Object _) => null);'), [
        Verdict.swallowed,
      ]);
    });

    test('a debugPrint is no log: release builds drop it', () {
      expect(
        verdicts(
          "try { a(); } catch (e) {\n"
          "  if (kDebugMode) debugPrint('failed: \$e');\n"
          "}",
        ),
        [Verdict.swallowed],
      );
    });

    test('accepts a log, a throw, or a use of the error', () {
      expect(
        verdicts(
          "try { a(); } catch (_) { _log.warning(_tag, 'x'); return null; }",
        ),
        [Verdict.handled],
      );
      expect(
        verdicts(
          "try { a(); } catch (e, st) {\n"
          "  AppLoggerService().caught(_tag, 'x', e, stackTrace: st);\n"
          "}",
        ),
        [Verdict.handled],
      );
      expect(verdicts('try { a(); } catch (e) { throw Wrapped(e); }'), [
        Verdict.handled,
      ]);
      expect(verdicts('try { a(); } catch (e) { return left(Failure(e)); }'), [
        Verdict.handled,
      ]);
      expect(verdicts('try { a(); } on FormatException { return null; }'), [
        Verdict.handled,
      ]);
      expect(
        verdicts(
          "f().catchError((Object e, StackTrace st) =>\n"
          "    logger.caught('t', 'm', e, stackTrace: st));",
        ),
        [Verdict.handled],
      );
    });

    test('reads past comments and strings', () {
      // A handler in a comment or a string is no handler.
      expect(
        handlers('// try { } catch (_) {}\nfinal s = "catch (_) {}";'),
        isEmpty,
      );
      // A brace in a string does not end the body; text naming the error
      // variable is no use of it.
      expect(
        verdicts(
          "try { a(); } catch (e) {\n"
          "  final s = '} e';\n"
          "  _log.error(_tag, 'x');\n"
          "}",
        ),
        [Verdict.handled],
      );
      expect(verdicts("try { a(); } catch (e) { show('e failed'); }"), [
        Verdict.swallowed,
      ]);
      expect(verdicts(r"try { a(); } catch (e) { show('$e'); }"), [
        Verdict.handled,
      ]);
    });
  });

  test('no handler on a money path drops an error without a log', () {
    final offenders = <String>[];
    var count = 0;
    for (final file in _moneyFiles()) {
      final source = file.readAsStringSync();
      for (final h in handlers(source)) {
        count++;
        if (h.verdict == Verdict.handled || _isAllowed(file.path, h)) continue;
        offenders.add(
          '${file.path}:${_lineOf(source, h.offset)}: ${h.kind} '
          '${h.verdict == Verdict.empty ? 'is empty' : 'drops its error without a log'}',
        );
      }
    }

    // A reader that finds nothing would pass for the wrong reason.
    expect(count, greaterThan(150));
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('every allowed handler still exists', () {
    final stale = [
      for (final a in _allowed)
        if (!_moneyFiles().any(
          (f) =>
              f.path.endsWith(a.file) &&
              handlers(f.readAsStringSync()).any(
                (h) => h.verdict != Verdict.handled && h.code.contains(a.code),
              ),
        ))
          '${a.file}: ${a.code}',
    ];
    expect(stale, isEmpty, reason: stale.join('\n'));
  });
}
