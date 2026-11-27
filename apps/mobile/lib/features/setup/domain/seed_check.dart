import 'dart:math';

import 'package:bip39_mnemonic/bip39_mnemonic.dart';

/// The check that the user wrote down a new recovery phrase, in steps.
///
/// The check walks the phrase in groups of [group] words: a 12-word phrase
/// takes three steps, a 24-word phrase six. Each step shows its group with
/// one word blank, and asks for that word among a few. So the user reads
/// the whole phrase again, a few words at a time, and a wrong answer sends
/// them back to it.
///
/// The other offers are words of the phrase from outside the group: the
/// user must know where a word goes, not only that it is in the phrase.
/// The other words of the group are on screen, so they are never offered:
/// they would be ruled out at a glance. A phrase with too few other words,
/// as one that repeats a word many times, fills in from the BIP39
/// wordlist, with words outside the phrase.
class SeedCheck {
  /// The position each step asks for, from 1, one in each group, in order.
  final List<int> positions;

  /// The words each step offers, in the order they show: the asked word
  /// once, at a random place, among other words.
  final List<List<String>> choices;

  final List<String> _words;

  SeedCheck._(this._words, this.positions, this.choices);

  /// How many words each step shows.
  static const group = 4;

  /// How many words each step offers.
  static const offered = 6;

  /// How many steps the check has.
  int get steps => positions.length;

  /// The positions that [step] shows, from 1: its group, in order.
  List<int> shown(int step) => _group(step, _words.length);

  static List<int> _group(int step, int length) => [
    for (var p = step * group + 1; p <= min((step + 1) * group, length); p++) p,
  ];

  /// Builds the check of [words], the words of the phrase in order.
  factory SeedCheck.create(List<String> words, Random random) {
    if (words.length < group) {
      // Only the count: the words are a secret.
      throw ArgumentError.value(words.length, 'words', 'too few words');
    }
    final steps = (words.length / group).ceil();
    final groups = [
      for (var step = 0; step < steps; step++) _group(step, words.length),
    ];
    final positions = [
      for (final shown in groups) shown[random.nextInt(shown.length)],
    ];

    final inPhrase = words.toSet();
    final outside = [
      for (final word in Language.english.list)
        if (!inPhrase.contains(word)) word,
    ];
    final choices = [
      for (final (step, position) in positions.indexed)
        _offers(words, groups[step], position, outside, random),
    ];

    return SeedCheck._(
      List.unmodifiable(words),
      List.unmodifiable(positions),
      List.unmodifiable(choices),
    );
  }

  /// The words offered for [position], whose group [shown] is on screen.
  static List<String> _offers(
    List<String> words,
    List<int> shown,
    int position,
    List<String> outside,
    Random random,
  ) {
    final onScreen = {for (final p in shown) words[p - 1]};
    final offers = <String>{words[position - 1]};
    final candidates = [
      ...[
        for (var p = 1; p <= words.length; p++)
          if (!shown.contains(p)) words[p - 1],
      ]..shuffle(random),
      // Drawn from the whole wordlist, so they tell nothing about the
      // phrase.
      ...(List.of(outside)..shuffle(random)),
    ];
    for (final word in candidates) {
      if (offers.length == offered) break;
      if (!onScreen.contains(word)) offers.add(word);
    }
    return List.unmodifiable(offers.toList()..shuffle(random));
  }

  /// Whether [word] is the word at the position that [step] asks for.
  ///
  /// A repeated word is right in any position that holds it, so the word
  /// itself is compared, not its place among the offers.
  bool accepts(int step, String word) {
    if (step < 0 || step >= positions.length) return false;
    return _words[positions[step] - 1] == word;
  }
}
