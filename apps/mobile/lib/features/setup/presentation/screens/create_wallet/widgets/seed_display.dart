import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_word_cell.dart';

/// The words of a recovery phrase, three per row, numbered.
///
/// The grid scrolls only when the words do not fit its height.
class MnemonicGridDisplay extends StatelessWidget {
  final String mnemonic;

  /// The position of a word to look at, from 1, such as the word that the
  /// check of the phrase got wrong.
  final int? highlight;

  const MnemonicGridDisplay({
    required this.mnemonic,
    this.highlight,
    super.key,
  });

  /// The grid of [mnemonic] with every word masked, for a hidden phrase.
  MnemonicGridDisplay.masked(String mnemonic, {this.highlight, super.key})
    : mnemonic = List.filled(mnemonic.split(' ').length, '•••••').join(' ');

  @override
  Widget build(BuildContext context) {
    final words = mnemonic.split(" ");

    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = 3;
        final aspectRatio = _calculateAspectRatio(
          constraints.maxWidth,
          crossAxisCount,
        );
        final needsScroll = _needsScroll(
          wordCount: words.length,
          constraints: constraints,
          crossAxisCount: crossAxisCount,
          aspectRatio: aspectRatio,
        );

        return GridView.builder(
          physics:
              needsScroll
                  ? const AlwaysScrollableScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
          shrinkWrap: !needsScroll,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 12.0,
            mainAxisSpacing: 12.0,
            childAspectRatio: aspectRatio,
          ),
          itemCount: words.length,
          itemBuilder: (context, index) {
            return SeedWordCell(
              number: index + 1,
              word: words[index],
              tone: index + 1 == highlight
                  ? SeedWordTone.focus
                  : SeedWordTone.plain,
            );
          },
        );
      },
    );
  }

  double _calculateAspectRatio(double availableWidth, int crossAxisCount) {
    final spacing = 12.0;
    final itemWidth =
        (availableWidth - (crossAxisCount - 1) * spacing) / crossAxisCount;
    const minItemHeight = 40.0;
    double ratio = itemWidth / minItemHeight;

    return ratio.clamp(2.0, 2.8);
  }

  bool _needsScroll({
    required int wordCount,
    required BoxConstraints constraints,
    required int crossAxisCount,
    required double aspectRatio,
  }) {
    final rowCount = (wordCount / crossAxisCount).ceil();
    final itemHeight = (constraints.maxWidth / crossAxisCount) / aspectRatio;
    final totalHeight = rowCount * itemHeight + (rowCount - 1) * 12;
    return totalHeight > constraints.maxHeight;
  }
}
