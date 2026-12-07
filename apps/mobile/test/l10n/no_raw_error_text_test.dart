import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The folders of the screens that move money: send, receive, swap, peg,
/// fee bump, Pix, merchant, and the PIN screens. The data layers keep the
/// text of an error for the logs; these show it, or not.
const _moneyRoots = [
  'lib/features/wallet/presentation',
  'lib/features/wallet/providers',
  'lib/features/swap/presentation',
  'lib/features/pix/hub/presentation',
  'lib/features/pix/receive_pix/presentation',
  'lib/features/pix/send_pix/presentation',
  'lib/features/pix/shared/presentation',
  'lib/features/pix/human_verification/presentation',
  'lib/features/merchant/presentation',
  'lib/features/cross_chain',
  'lib/features/setup/presentation/screens/pin_setup',
  'lib/app/session/widgets',
];

/// Debug-only tools: their routes exist only in debug builds.
const _excluded = ['lib/features/wallet/presentation/screens/dev/'];

/// Shown on purpose, and why.
const _allowed = {
  // The Pix provider's own refusal reason: its reasons are no closed list,
  // so the screen shows them (see `PixHubFailure.providerReason`). It is
  // the provider's answer to the user, not an exception or a core text.
  'lib/features/pix/hub/presentation/widgets/pix_hub_labels.dart':
      't.pix_hub_failure_provider_refused_reason(reason)',
  // Behind `kDebugMode`: release builds never show it.
  'lib/features/pix/receive_pix/presentation/widgets/account_limits_display_widget.dart':
      't.pix_receive_details(technical)',
};

/// Names that hold an error, or a part of one, in this code base.
const _errorNames =
    r'(?:e|ex|err|error|exception|failure|f|cause|reason|detail|technical'
    r'|rawMsg|stackTrace)';

/// The text of an error, read into what goes to the screen.
final _rawText = [
  // `e.toString()`, `failure.message`, `error.description`, ...
  RegExp(
    '\\b$_errorNames\\b[!?]?\\s*\\.\\s*'
    r'(?:toString\(\)|message\b|description\b|customDescription\b'
    r'|rawMessage\b|diagnostic\b|detail\b|getTechnicalMessage\(\))',
  ),
  // `'$e'`, `'${error.message}'`
  RegExp('\\\$\\{?\\s*$_errorNames\\b'),
  // The fields that hold a core or server text, whoever holds them.
  RegExp(r'\.(?:rawMessage|customDescription|technicalMessage)\b'),
];

/// A whole argument that is an error, or its text: `t.x(reason)`,
/// `t.x(detail ?? '')`.
final _bareError = RegExp('^$_errorNames(?:!|\\s*\\?\\?\\s*\'\')?\$');

/// Where text goes to the screen: a `Text`, a snack bar, a translation,
/// the message of a status view or a notice, or the error of a form.
final _sinks = [
  RegExp(r'\b(?:Text|SelectableText)(?:\.rich)?\('),
  RegExp(r'\bAppSnackBar\.\w+\('),
  RegExp(r'\b(?:t|l10n|loc)\.\w+\('),
  RegExp(r'AppLocalizations\.of\(\s*\w+\s*,?\s*\)\.\w+\('),
  RegExp(r'\bsetError\('),
  RegExp(r'\b_(?:show|build)\w*Error\w*\('),
];

/// Values that become copy: a statement that sets a field or a variable
/// named for an error or a message, and the arm of a switch that binds
/// the value it shows (`final error => ...`).
final _copyValues = RegExp(
  r'(?:^\s*(?:final\s+|var\s+|String\??\s+)?\w*(?:[Ee]rror|[Mm]essage)'
  r'\s*=(?![=>])\s*|\bfinal\s+\w+\s*=>\s*)',
  multiLine: true,
);

/// Named arguments of widgets that carry copy.
final _copyArgs = RegExp(r'\b(?:message|details|errorText|subtitle|title):\s*');

/// A translation call: a bare error passed to it is shown.
final _l10nCall = RegExp(
  r'^(?:(?:t|l10n|loc)\.\w+\(|AppLocalizations\.of\(\s*\w+\s*,?\s*\)\.\w+\()',
);

/// The source from [start] up to the parenthesis that closes the call
/// opened just before it, or up to the end of a named argument.
String _until(String source, int start, {required bool namedArg}) {
  var depth = 0;
  String? quote;
  for (var i = start; i < source.length; i++) {
    final c = source[i];
    if (quote != null) {
      if (c == '\\') {
        i++;
      } else if (c == quote) {
        quote = null;
      }
      continue;
    }
    switch (c) {
      case "'" || '"':
        quote = c;
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        if (depth == 0) return source.substring(start, i);
        depth--;
      case ',' || ';':
        if (depth == 0 && namedArg) return source.substring(start, i);
    }
  }
  return source.substring(start);
}

/// The top-level arguments of [args].
List<String> _split(String args) {
  final parts = <String>[];
  var depth = 0;
  var from = 0;
  String? quote;
  for (var i = 0; i < args.length; i++) {
    final c = args[i];
    if (quote != null) {
      if (c == quote) quote = null;
      continue;
    }
    switch (c) {
      case "'" || '"':
        quote = c;
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        depth--;
      case ',':
        if (depth == 0) {
          parts.add(args.substring(from, i).trim());
          from = i + 1;
        }
    }
  }
  parts.add(args.substring(from).trim());
  return parts.where((p) => p.isNotEmpty).toList();
}

/// [source] without its `//` comments. A `//` inside a string, as in a
/// URL, stays.
String _withoutComments(String source) => source
    .split('\n')
    .map((line) {
      String? quote;
      for (var i = 0; i < line.length; i++) {
        final c = line[i];
        if (quote != null) {
          if (c == '\\') {
            i++;
          } else if (c == quote) {
            quote = null;
          }
        } else if (c == "'" || c == '"') {
          quote = c;
        } else if (line.startsWith('//', i)) {
          return line.substring(0, i);
        }
      }
      return line;
    })
    .join('\n');

/// What a sink at [match] shows, when it shows the text of an error.
String? _violation(String source, Match match, {required bool namedArg}) {
  final args = _until(source, match.end, namedArg: namedArg);
  final shown =
      source.substring(match.start, match.end) + args + (namedArg ? '' : ')');
  if (_rawText.any((r) => r.hasMatch(args))) return shown;
  final isL10n = _l10nCall.hasMatch(shown);
  if ((isL10n || namedArg) && _split(args).any(_bareError.hasMatch)) {
    return shown;
  }
  return null;
}

/// Every place of [source] that shows the text of an error.
List<String> rawErrorsShown(String source) {
  final code = _withoutComments(source);
  final found = <String>[];
  for (final sink in _sinks) {
    for (final match in sink.allMatches(code)) {
      found.addAll([?_violation(code, match, namedArg: false)]);
    }
  }
  for (final match in _copyArgs.allMatches(code)) {
    found.addAll([?_violation(code, match, namedArg: true)]);
  }
  for (final match in _copyValues.allMatches(code)) {
    final value = _until(code, match.end, namedArg: true);
    if (_rawText.any((r) => r.hasMatch(value))) {
      found.add(code.substring(match.start, match.end) + value);
    }
  }
  return found;
}

/// No screen that moves money shows the text of an exception, of the core
/// or of a server. Each shows the copy of a typed error in the user's
/// language; the text stays in the logs.
void main() {
  group('the scanner', () {
    test('finds the ways an error text reached the screen', () {
      const shown = [
        "AppSnackBar.error(context, t.error_generic(e.toString()));",
        't.speed_up_failed(failure.message)',
        "t.wallet_holding_unexpected_error('\$error')",
        "Text(error.toString())",
        "t.receive_qr_error(detail ?? '')",
        't.error_generic(reason)',
        'AppSnackBar.error(context, err.rawMessage ?? fallback)',
        '_buildErrorScreen(context, error.toString())',
        'PixStatusView(message: widget.error.description)',
        'SendNotice(message: error)',
        'controller.setError(e.toString())',
        'Text(state.error!.customDescription!)',
        '_quoteError = error.message;',
        'final message = isMismatch ? copy : error.message;',
        "final error => error.message,",
      ];
      for (final line in shown) {
        expect(rawErrorsShown(line), isNotEmpty, reason: line);
      }
    });

    test('lets the copy of a typed error through', () {
      const copy = [
        't.wallet_send_tx_error(error.localize(context))',
        'AppSnackBar.error(context, humanizeError(context, e))',
        'Text(pegErrorText(t, error))',
        'PixStatusView(message: errorMessage)',
        'Text(widget.description!)',
        'Text(sats.toString())',
        "Text(Localizations.localeOf(context).toString())",
        't.swap_min_value_sats(_formatSats(error.minimumSat))',
        '// t.error_generic(e.toString())',
      ];
      for (final line in copy) {
        expect(rawErrorsShown(line), isEmpty, reason: line);
      }
    });
  });

  test('no money screen shows the text of an error', () {
    final shown = <String>[];
    for (final root in _moneyRoots) {
      final files = Directory(root)
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => !f.path.endsWith('.g.dart'))
          .where((f) => !f.path.endsWith('.freezed.dart'))
          .where((f) => !_excluded.any(f.path.startsWith));
      for (final file in files) {
        final path = file.path;
        for (final found in rawErrorsShown(file.readAsStringSync())) {
          final flat = found.replaceAll(RegExp(r'\s+'), '');
          final allowed = _allowed[path]?.replaceAll(RegExp(r'\s+'), '');
          if (allowed != null && flat.contains(allowed)) continue;
          shown.add('$path: ${found.replaceAll(RegExp(r'\s+'), ' ')}');
        }
      }
    }
    expect(shown, isEmpty);
  });

  test('the screens left out open only in debug builds', () {
    final routes = File('lib/features/wallet/routes.dart').readAsStringSync();
    final start = routes.indexOf('List<RouteBase> _devRoutes() {');
    expect(start, isNot(-1));
    final body = _until(
      routes,
      start + 'List<RouteBase> _devRoutes() {'.length,
      namedArg: false,
    );
    expect(body.trimLeft(), startsWith('if (!kDebugMode) return const [];'));
    for (final screen in ['RawTxDumpScreen', 'SwapSimulatorScreen']) {
      expect(body, contains('$screen('), reason: screen);
      expect(
        RegExp('$screen\\(').allMatches(routes).length,
        1,
        reason: '$screen opens from the debug routes only',
      );
    }
  });
}
