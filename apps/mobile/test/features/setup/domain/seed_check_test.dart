import 'dart:isolate';
import 'dart:math';

import 'package:bip39_mnemonic/bip39_mnemonic.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/setup/domain/seed_check.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';

import '../../../support/memory_key_store.dart';

/// BIP39 test vectors (trezor/python-mnemonic, vectors.json) whose phrase
/// repeats words, with their entropy.
const _repeated = [
  (
    entropy: '00000000000000000000000000000000',
    phrase:
        'abandon abandon abandon abandon abandon abandon abandon abandon '
        'abandon abandon abandon about',
  ),
  (
    entropy: '7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f',
    phrase:
        'legal winner thank year wave sausage worth useful legal winner '
        'thank yellow',
  ),
  (
    entropy: '80808080808080808080808080808080',
    phrase:
        'letter advice cage absurd amount doctor acoustic avoid letter '
        'advice cage above',
  ),
  (
    entropy: 'ffffffffffffffffffffffffffffffff',
    phrase: 'zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong',
  ),
  (
    entropy: '0000000000000000000000000000000000000000000000000000000000000000',
    phrase:
        'abandon abandon abandon abandon abandon abandon abandon abandon '
        'abandon abandon abandon abandon abandon abandon abandon abandon '
        'abandon abandon abandon abandon abandon abandon abandon art',
  ),
  (
    entropy: '7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f',
    phrase:
        'legal winner thank year wave sausage worth useful legal winner '
        'thank year wave sausage worth useful legal winner thank year wave '
        'sausage worth title',
  ),
  (
    entropy: '8080808080808080808080808080808080808080808080808080808080808080',
    phrase:
        'letter advice cage absurd amount doctor acoustic avoid letter '
        'advice cage absurd amount doctor acoustic avoid letter advice cage '
        'absurd amount doctor acoustic bless',
  ),
  (
    entropy: 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff',
    phrase:
        'zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo '
        'zoo zoo zoo zoo zoo zoo vote',
  ),
];

/// A 24-word phrase without repeats (SeedQR specification).
const _distinct24 =
    'attack pizza motion avocado network gather crop fresh patrol unusual '
    'wild holiday candy pony ranch winter theme error hybrid van cereal '
    'salon goddess expire';

/// A 12-word phrase without repeats (SeedQR specification).
const _distinct12 =
    'forum undo fragile fade shy sign arrest garment culture tube off merit';

final _wordlist = Language.english.list.toSet();

List<int> _bytes(String hex) => [
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
];

/// Why [check] of [words] breaks the rules of the check, or null.
String? _violation(SeedCheck check, List<String> words) {
  final steps = (words.length / SeedCheck.group).ceil();
  if (check.steps != steps) return '${check.steps} steps';
  if (check.choices.length != steps) return '${check.choices.length} sets';

  final inPhrase = words.toSet();
  for (var step = 0; step < steps; step++) {
    // Each step shows its own group of words, in order, and asks for one.
    final first = step * SeedCheck.group + 1;
    final shown = check.shown(step);
    final expected = [
      for (var p = first; p < first + SeedCheck.group; p++)
        if (p <= words.length) p,
    ];
    if (shown.join(',') != expected.join(',')) return 'step $step shows $shown';
    final position = check.positions[step];
    if (!shown.contains(position)) return 'step $step asks outside its group';

    final choices = check.choices[step];
    final word = words[position - 1];
    if (choices.length != SeedCheck.offered) {
      return 'step $step offers ${choices.length}';
    }
    if (choices.toSet().length != choices.length) {
      return 'step $step repeats a word';
    }
    if (choices.where((w) => w == word).length != 1) {
      return 'step $step lacks its word';
    }
    // A word on screen, offered for the blank, is ruled out at a glance.
    final onScreen = {for (final p in shown) words[p - 1]};
    if (choices.any((w) => w != word && onScreen.contains(w))) {
      return 'step $step offers a word on screen';
    }
    if (!choices.every(_wordlist.contains)) return 'not a BIP39 word';

    // Words of the phrase come first: words from the wordlist fill in
    // only when the phrase has too few other words.
    final fromPhrase = inPhrase.difference(onScreen).length;
    final outside = choices.where((w) => !inPhrase.contains(w)).length;
    final expectedOutside = max(0, SeedCheck.offered - 1 - fromPhrase);
    if (outside != expectedOutside) {
      return 'step $step offers $outside words outside the phrase';
    }

    // The right word passes; every other offer fails.
    if (!check.accepts(step, word)) return 'step $step refuses its word';
    for (final other in choices.where((w) => w != word)) {
      if (check.accepts(step, other)) return 'step $step accepts "$other"';
    }
  }
  return null;
}

/// Builds and verifies the check of each phrase with its own seed. Returns
/// the failures.
List<String> _verifyAll(List<String> phrases, int seeds) {
  final failures = <String>[];
  for (final (n, phrase) in phrases.indexed) {
    final words = phrase.split(' ');
    for (var seed = 0; seed < seeds; seed++) {
      final violation = _violation(
        SeedCheck.create(words, Random(n * seeds + seed)),
        words,
      );
      if (violation != null) failures.add('phrase $n seed $seed: $violation');
    }
  }
  return failures;
}

void _verifyAndReply((SendPort, List<String>, int) message) {
  final (reply, phrases, seeds) = message;
  reply.send(('done', _verifyAll(phrases, seeds)));
}

/// Verifies in an isolate that is killed after [limit]: a check that never
/// ends must fail the test, not freeze the runner.
Future<List<String>> _verifyWithin(
  Duration limit,
  List<String> phrases,
  int seeds,
) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_verifyAndReply, (
    port.sendPort,
    phrases,
    seeds,
  ), onError: port.sendPort);
  try {
    final message = await port.first.timeout(limit);
    if (message case (String _, final List<String> failures)) return failures;
    throw StateError('the isolate failed: $message');
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void main() {
  test('the vectors are valid BIP39 phrases', () {
    for (final vector in _repeated) {
      expect(
        Mnemonic(_bytes(vector.entropy), Language.english).sentence,
        vector.phrase,
      );
    }
    Mnemonic.fromSentence(_distinct12, Language.english);
    Mnemonic.fromSentence(_distinct24, Language.english);
  });

  test('every vector can be answered, and only with the right words', () async {
    final failures = await _verifyWithin(const Duration(seconds: 30), [
      for (final vector in _repeated) vector.phrase,
      _distinct12,
      _distinct24,
    ], 300);
    expect(failures, isEmpty);
  });

  test('a 12-word phrase takes three steps, a 24-word phrase six', () {
    expect(SeedCheck.create(_distinct12.split(' '), Random(0)).steps, 3);
    expect(SeedCheck.create(_distinct24.split(' '), Random(0)).steps, 6);
  });

  test('the right word takes any place among the offers', () {
    final words = _distinct12.split(' ');
    final places = <int>{};
    for (var seed = 0; seed < 100; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      for (final (step, position) in check.positions.indexed) {
        places.add(check.choices[step].indexOf(words[position - 1]));
      }
    }
    // The offers must not tell the right word by its place.
    expect(places, unorderedEquals(List.generate(SeedCheck.offered, (i) => i)));
  });

  test('a phrase without repeats offers its own words from outside the '
      'group on screen', () {
    final words = _distinct12.split(' ');
    for (var seed = 0; seed < 50; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      for (var step = 0; step < check.steps; step++) {
        final shown = check.shown(step).map((p) => words[p - 1]).toSet();
        final asked = words[check.positions[step] - 1];
        final others = check.choices[step].where((w) => w != asked);
        expect(words, containsAll(others));
        expect(others.where(shown.contains), isEmpty);
      }
    }
  });

  test('a word repeated in the phrase is offered once, and is right', () {
    final words = _repeated[0].phrase.split(' ');
    for (var seed = 0; seed < 50; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      for (final (step, position) in check.positions.indexed) {
        final word = words[position - 1];
        expect(check.choices[step].where((w) => w == word), hasLength(1));
        expect(check.accepts(step, word), isTrue);
      }
    }
  });

  test('any position of a 24-word phrase can be asked', () {
    final words = _distinct24.split(' ');
    final asked = <int>{};
    for (var seed = 0; seed < 300; seed++) {
      asked.addAll(SeedCheck.create(words, Random(seed)).positions);
    }
    expect(asked, hasLength(words.length));
  });

  group('refuses', () {
    final words = _distinct12.split(' ');
    final check = SeedCheck.create(words, Random(7));

    test('the word of another position', () {
      final [first, second, _] = check.positions;
      expect(check.accepts(0, words[second - 1]), isFalse);
      expect(check.accepts(0, words[first - 1]), isTrue);
    });

    test('a step outside the check', () {
      final word = words[check.positions.first - 1];
      expect(check.accepts(-1, word), isFalse);
      expect(check.accepts(check.steps, word), isFalse);
    });
  });

  test('a phrase shorter than a group is refused, without its words in '
      'the error', () {
    expect(
      () => SeedCheck.create(['secret', 'seed'], Random(0)),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.toString(),
          'message',
          allOf(isNot(contains('secret')), isNot(contains('seed'))),
        ),
      ),
    );
  });

  test('the checks of many new phrases are built in bounded time and can '
      'all be answered', () async {
    final store = MnemonicStoreImpl(keyStore: MemoryKeyStore());
    final short = [
      for (var i = 0; i < 2000; i++)
        store.generateMnemonic(extendedPhrase: false),
    ];
    final long = [
      for (var i = 0; i < 600; i++)
        store.generateMnemonic(extendedPhrase: true),
    ];
    int repeating(List<String> phrases) => phrases.where((phrase) {
      final words = phrase.split(' ');
      return words.toSet().length < words.length;
    }).length;
    // About 3.2% of 12-word phrases repeat a word, 12.6% of 24-word ones:
    // about 64 and 76 here.
    expect(repeating(short), greaterThan(20));
    expect(repeating(long), greaterThan(30));

    final failures = await _verifyWithin(const Duration(seconds: 30), [
      ...short,
      ...long,
    ], 3);
    expect(failures, isEmpty);
  });
}
