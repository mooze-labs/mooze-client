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

/// A 24-word phrase made for these tests: "abandon" twelve times, then
/// twelve other words. With thirteen different words it fills the grid
/// from the phrase alone, and half of its checks ask "abandon" twice.
const _halfAbandon = (
  entropy: '0000000000000000000000000000000007f7f7f7f7f7f7f7f7f7f7f808080808',
  phrase:
      'abandon abandon abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon legal winner thank year wave sausage '
      'worth useful letter advice cage blue',
);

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

Map<String, int> _counts(Iterable<String> words) {
  final counts = <String, int>{};
  for (final word in words) {
    counts[word] = (counts[word] ?? 0) + 1;
  }
  return counts;
}

/// The right answer: for each asked position, a word of the grid not used
/// yet that holds the word of the phrase there.
Map<int, int>? _solve(SeedCheck check, List<String> words) {
  final chosen = <int, int>{};
  for (final position in check.positions) {
    final index = check.choices.indexed
        .where((choice) => !chosen.containsValue(choice.$1))
        .where((choice) => choice.$2 == words[position - 1])
        .firstOrNull
        ?.$1;
    if (index == null) return null;
    chosen[position] = index;
  }
  return chosen;
}

/// Why [check] of [words] breaks the rules of the check, or null.
String? _violation(SeedCheck check, List<String> words) {
  final positions = check.positions;
  if (positions.length != SeedCheck.asked) return 'asks ${positions.length}';
  if (positions.toSet().length != positions.length) return 'repeats a slot';
  for (var i = 0; i < positions.length; i++) {
    if (positions[i] < 1 || positions[i] > words.length) return 'off range';
    if (i > 0 && positions[i] <= positions[i - 1]) return 'not in order';
  }
  if (check.choices.length != SeedCheck.offered) {
    return 'offers ${check.choices.length}';
  }

  // Each asked word shows once per asked position that needs it, any other
  // word once.
  final asked = _counts([for (final p in positions) words[p - 1]]);
  for (final MapEntry(key: word, value: count) in _counts(
    check.choices,
  ).entries) {
    if (count != (asked[word] ?? 1)) return '$count × an offered word';
  }

  // Words outside the phrase come only when the phrase has too few
  // different words, from the wordlist.
  final inPhrase = words.toSet();
  final outside = check.choices.where((w) => !inPhrase.contains(w)).length;
  final fromPhrase = min(
    SeedCheck.offered,
    asked.values.fold(0, (a, b) => a + b) +
        inPhrase.difference(asked.keys.toSet()).length,
  );
  if (outside != SeedCheck.offered - fromPhrase) return '$outside outside';
  if (!check.choices.every(_wordlist.contains)) return 'not a BIP39 word';

  // The right words pass; one wrong word fails.
  final right = _solve(check, words);
  if (right == null) return 'cannot be answered';
  if (!check.accepts(right)) return 'refuses the right words';
  final first = positions.first;
  final wrong = check.choices.indexWhere((w) => w != words[first - 1]);
  if (check.accepts({...right, first: wrong})) return 'accepts a wrong word';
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
    for (final vector in [..._repeated, _halfAbandon]) {
      expect(
        Mnemonic(_bytes(vector.entropy), Language.english).sentence,
        vector.phrase,
      );
    }
    Mnemonic.fromSentence(_distinct12, Language.english);
    Mnemonic.fromSentence(_distinct24, Language.english);
  });

  test('every vector with repeated words can be answered, and only with '
      'the right words', () async {
    final failures = await _verifyWithin(const Duration(seconds: 30), [
      for (final vector in [..._repeated, _halfAbandon]) vector.phrase,
    ], 300);
    expect(failures, isEmpty);
  });

  test('a repeated word asked twice shows twice in the grid', () {
    final words = _repeated[1].phrase.split(' ');
    var both = 0;
    for (var seed = 0; seed < 400; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      final asked = [for (final p in check.positions) words[p - 1]];
      for (final word in asked.toSet()) {
        final times = asked.where((w) => w == word).length;
        if (times < 2) continue;
        both++;
        expect(check.choices.where((w) => w == word), hasLength(times));
      }
    }
    // Three pairs: about one check in seven asks both words of a pair.
    expect(both, greaterThan(20));
  });

  test('a phrase made of one word is answered with that word in each '
      'slot, among words outside the phrase', () {
    final words = _repeated[0].phrase.split(' ');
    final outside = <String>{};
    for (var seed = 0; seed < 50; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      final abandons = check.positions.where((p) => p != 12).length;
      expect(check.choices.where((w) => w == 'abandon'), hasLength(abandons));
      // "about" once, asked or not; nine or eight words outside the phrase.
      expect(check.choices.where((w) => w == 'about'), hasLength(1));
      final others = check.choices.where((w) => w != 'abandon' && w != 'about');
      expect(others, hasLength(SeedCheck.offered - abandons - 1));
      outside.addAll(others);
    }
    // Drawn from the whole wordlist, not from the words next to the
    // phrase's own: some 400 draws give hundreds of different words.
    expect(outside.length, greaterThan(200));
  });

  test('a 12-word phrase without repeats offers its own twelve words, '
      'shuffled', () {
    final words = _distinct12.split(' ');
    var askedFirst = 0;
    for (var seed = 0; seed < 50; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      expect(check.choices, unorderedEquals(words));
      final asked = [for (final p in check.positions) words[p - 1]];
      if (check.choices.take(SeedCheck.asked).join() == asked.join()) {
        askedFirst++;
      }
    }
    // The grid must not tell the asked words by their place.
    expect(askedFirst, lessThan(5));
  });

  test('a 24-word phrase without repeats offers twelve of its words, the '
      'asked ones among them', () {
    final words = _distinct24.split(' ');
    for (var seed = 0; seed < 50; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      expect(check.choices.toSet(), hasLength(SeedCheck.offered));
      expect(words, containsAll(check.choices));
      expect(
        check.choices,
        containsAll([for (final p in check.positions) words[p - 1]]),
      );
    }
  });

  test('any position can be asked and any word of a 24-word phrase '
      'offered', () {
    final words = _distinct24.split(' ');
    final asked = <int>{};
    final offered = <String>{};
    for (var seed = 0; seed < 300; seed++) {
      final check = SeedCheck.create(words, Random(seed));
      asked.addAll(check.positions);
      offered.addAll(check.choices);
    }
    expect(asked, hasLength(words.length));
    expect(offered, unorderedEquals(words));
  });

  group('refuses', () {
    final words = _repeated[0].phrase.split(' ');
    // Positions 1, 2 and 12: abandon, abandon, about.
    late SeedCheck check;
    late Map<int, int> right;

    setUp(() {
      check = [
        for (var seed = 0; seed < 100; seed++)
          SeedCheck.create(words, Random(seed)),
      ].firstWhere((check) => check.positions.contains(12));
      right = _solve(check, words)!;
    });

    test('a missing slot', () {
      expect(check.accepts(right), isTrue);
      expect(check.accepts({...right}..remove(check.positions.first)), isFalse);
    });

    test('one word of the grid in two slots that need it', () {
      final [first, second, _] = check.positions;
      expect(words[first - 1], 'abandon');
      expect(words[second - 1], 'abandon');
      expect(check.accepts({...right, second: right[first]!}), isFalse);
    });

    test('an index outside the grid', () {
      expect(
        check.accepts({...right, check.positions.first: SeedCheck.offered}),
        isFalse,
      );
      expect(check.accepts({...right, check.positions.first: -1}), isFalse);
    });

    test('a word outside the phrase', () {
      final outside = check.choices.indexWhere(
        (w) => w != 'abandon' && w != 'about',
      );
      expect(
        check.accepts({...right, check.positions.first: outside}),
        isFalse,
      );
    });
  });

  test('a phrase too short to ask three words is refused, without its '
      'words in the error', () {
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

    // 7,800 checks: about a second in a debug test run.
    final failures = await _verifyWithin(const Duration(seconds: 30), [
      ...short,
      ...long,
    ], 3);
    expect(failures, isEmpty);
  });
}
