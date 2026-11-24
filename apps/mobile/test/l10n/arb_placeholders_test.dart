import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _languages = ['pt', 'en', 'es'];

Map<String, dynamic> _arb(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;

/// The texts of [arb]: its keys without the `@` metadata.
Map<String, String> _texts(Map<String, dynamic> arb) => {
  for (final entry in arb.entries)
    if (!entry.key.startsWith('@')) entry.key: entry.value as String,
};

/// The ICU arguments of [text]: `{name}`, and the `{count, plural, …}`
/// selector with the arguments inside its branches. A brace at an even
/// depth opens an argument; at an odd depth, a branch of a plural or a
/// select, whose text is no argument name.
Set<String> placeholdersOf(String text) {
  final names = <String>{};
  final name = RegExp(r'\s*([A-Za-z_][A-Za-z0-9_]*)\s*[,}]');
  var depth = 0;
  for (var i = 0; i < text.length; i++) {
    switch (text[i]) {
      case '{':
        if (depth.isEven) {
          final match = name.matchAsPrefix(text, i + 1);
          if (match != null) names.add(match.group(1)!);
        }
        depth++;
      case '}':
        depth--;
    }
  }
  return names;
}

/// Every key exists in the three languages, and each text takes the same
/// arguments as its Portuguese template, so no language drops a value or
/// asks for one the code never passes.
void main() {
  final arbs = {for (final l in _languages) l: _arb(l)};
  final texts = {for (final l in _languages) l: _texts(arbs[l]!)};

  test('the argument reader sees plural branches and plain arguments', () {
    expect(placeholdersOf('Para {name}'), {'name'});
    expect(placeholdersOf('{count, plural, =1{1 hora} other{{count} horas}}'), {
      'count',
    });
    expect(
      placeholdersOf('{count, plural, =0{sem UTXOs} other{{count} de {name}}}'),
      {'count', 'name'},
    );
    expect(placeholdersOf('Sem argumento.'), isEmpty);
  });

  for (final language in _languages.skip(1)) {
    test('every Portuguese key exists in $language, and the reverse', () {
      final pt = texts['pt']!.keys.toSet();
      final other = texts[language]!.keys.toSet();
      expect(pt.difference(other), isEmpty, reason: 'missing in $language');
      expect(other.difference(pt), isEmpty, reason: 'missing in pt');
    });

    test('every $language text takes the arguments of its pt text', () {
      final differences = [
        for (final MapEntry(:key, value: pt) in texts['pt']!.entries)
          if (texts[language]![key] case final translated?)
            if (!_sameSet(placeholdersOf(pt), placeholdersOf(translated)))
              '$key: pt ${placeholdersOf(pt)}, '
                  '$language ${placeholdersOf(translated)}',
      ];
      expect(differences, isEmpty);
    });
  }

  test('every argument the template declares is in its pt text', () {
    final pt = arbs['pt']!;
    final unused = <String>[];
    for (final MapEntry(:key, value: text) in texts['pt']!.entries) {
      final meta = pt['@$key'];
      if (meta is! Map<String, dynamic>) continue;
      final declared =
          (meta['placeholders'] as Map<String, dynamic>?)?.keys.toSet() ??
          <String>{};
      final missing = declared.difference(placeholdersOf(text));
      if (missing.isNotEmpty) unused.add('$key: $missing');
    }
    expect(unused, isEmpty);
  });
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
