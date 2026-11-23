import 'dart:math';

import 'package:bip39_mnemonic/bip39_mnemonic.dart';

/// The check that the user wrote down a new recovery phrase: the user puts
/// the right word in a few asked positions, choosing from a grid of words.
///
/// A phrase can hold the same word more than once ("legal winner thank
/// year wave sausage worth useful legal winner thank yellow"). Each word of
/// the grid fills one position only, so the grid holds an asked word once
/// for each asked position that needs it, and a choice is known by its
/// index in [choices], not by its text.
class SeedCheck {
  /// The asked positions in the phrase, from 1, in ascending order.
  final List<int> positions;

  /// The words to choose from, in the order the grid shows them.
  final List<String> choices;

  final List<String> _words;

  SeedCheck._(this._words, this.positions, this.choices);

  /// How many positions the check asks for.
  static const asked = 3;

  /// How many words the grid offers.
  static const offered = 12;

  /// Builds the check of [words], the words of the phrase in order.
  ///
  /// The grid holds the asked words, then other words of the phrase, each
  /// once, as it always did: all twelve words of a 12-word phrase without
  /// repeats. A phrase with repeats can have fewer different words than the
  /// grid holds. The rest then comes from the BIP39 English wordlist, from
  /// words outside the phrase and at random, so they tell nothing about it.
  /// Built from shuffles, so it ends for any phrase: drawing words of the
  /// phrase until enough different ones came up never ends on such a phrase.
  factory SeedCheck.create(List<String> words, Random random) {
    if (words.length < asked) {
      // Only the count: the words are a secret.
      throw ArgumentError.value(words.length, 'words', 'too few words');
    }
    final all = List.generate(words.length, (i) => i + 1)..shuffle(random);
    final positions = all.take(asked).toList()..sort();

    final choices = [for (final position in positions) words[position - 1]];
    final inGrid = choices.toSet();
    final others = [
      for (var position = 1; position <= words.length; position++)
        if (!positions.contains(position)) words[position - 1],
    ]..shuffle(random);
    for (final word in others) {
      if (choices.length == offered) break;
      if (inGrid.add(word)) choices.add(word);
    }

    if (choices.length < offered) {
      final inPhrase = words.toSet();
      final outside = [
        for (final word in Language.english.list)
          if (!inPhrase.contains(word)) word,
      ]..shuffle(random);
      choices.addAll(outside.take(offered - choices.length));
    }

    return SeedCheck._(
      List.unmodifiable(words),
      List.unmodifiable(positions),
      List.unmodifiable(choices..shuffle(random)),
    );
  }

  /// Whether [chosen], the index in [choices] chosen for each asked
  /// position, puts the right word in every asked position.
  ///
  /// One choice cannot fill two positions, even when both need its word:
  /// the user must pick the word once for each position.
  bool accepts(Map<int, int> chosen) {
    if (chosen.values.toSet().length != chosen.length) return false;
    for (final position in positions) {
      final index = chosen[position];
      if (index == null || index < 0 || index >= choices.length) return false;
      if (choices[index] != _words[position - 1]) return false;
    }
    return true;
  }
}
