import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/word_selection_item.dart';

/// The words to choose from, three per row.
///
/// The same word can show more than once, one for each position that needs
/// it, so a word is known by its index in [shuffledWords].
///
/// The grid does not scroll: the page around it scrolls when the words do
/// not fit, for example with large text.
class WordSelectionGrid extends StatelessWidget {
  final List<String> shuffledWords;

  final void Function(int index) onWordSelected;

  /// The position that the word at an index fills, or null while it is not
  /// chosen.
  final int? Function(int index) getWordPosition;

  const WordSelectionGrid({
    super.key,
    required this.shuffledWords,
    required this.onWordSelected,
    required this.getWordPosition,
  });

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        // A word keeps a 48 pt touch target at any width.
        mainAxisExtent: 52,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: shuffledWords.length,
      itemBuilder: (context, index) {
        final position = getWordPosition(index);
        return WordSelectionItem(
          word: shuffledWords[index],
          isSelected: position != null,
          position: position,
          onTap: () => onWordSelected(index),
        );
      },
    );
  }
}
