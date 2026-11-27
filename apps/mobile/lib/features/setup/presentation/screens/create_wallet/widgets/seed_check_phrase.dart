import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_word_cell.dart';
import 'package:mooze_mobile/themes/motion.dart';

/// The words of a check step: a group of the phrase, one numbered word per
/// row, with the asked word blank.
///
/// A few words at a time keep the screen light, and the rows read as the
/// written copy does, so the user finds the blank on it at a glance. The
/// page around the rows scrolls when they do not fit, as with large text,
/// and brings the blank into view.
class SeedCheckPhrase extends StatefulWidget {
  const SeedCheckPhrase({
    super.key,
    required this.words,
    required this.shown,
    required this.blank,
    this.picked,
    this.pickedRight = false,
  });

  /// The words of the whole phrase.
  final List<String> words;

  /// The positions of the group on screen, from 1, in order.
  final List<int> shown;

  /// The asked position, from 1, or null once every step is answered.
  final int? blank;

  /// The word picked for the blank, while its answer shows.
  final String? picked;

  /// Whether [picked] is the right word.
  final bool pickedRight;

  @override
  State<SeedCheckPhrase> createState() => _SeedCheckPhraseState();
}

class _SeedCheckPhraseState extends State<SeedCheckPhrase> {
  static const double _gap = 8;

  final _blankKey = GlobalKey();

  /// The position that holds [_blankKey]. It stays once the check is
  /// answered, so the last answer fades to a plain word in place.
  int? _keyed;

  @override
  void initState() {
    super.initState();
    _keyed = widget.blank;
    _revealBlank();
  }

  @override
  void didUpdateWidget(SeedCheckPhrase oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.blank == oldWidget.blank) return;
    _keyed = widget.blank ?? _keyed;
    _revealBlank();
  }

  /// Scrolls the page until the blank shows, after the frame that lays it
  /// out. A blank already in view stays where it is.
  void _revealBlank() {
    if (widget.blank == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cell = _blankKey.currentContext;
      if (!mounted || cell == null) return;
      Scrollable.ensureVisible(
        cell,
        duration: Motion.of(context, Motion.durationEmphasis),
        curve: Motion.curveMove,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, position) in widget.shown.indexed) ...[
          if (index > 0) const SizedBox(height: _gap),
          _cell(position),
        ],
      ],
    );
  }

  Widget _cell(int position) {
    final key = position == _keyed ? _blankKey : null;
    if (position != widget.blank) {
      return SeedWordCell(
        key: key,
        number: position,
        word: widget.words[position - 1],
        large: true,
      );
    }
    final picked = widget.picked;
    return SeedWordCell(
      key: _blankKey,
      number: position,
      word: picked,
      large: true,
      tone: picked == null
          ? SeedWordTone.focus
          : widget.pickedRight
          ? SeedWordTone.right
          : SeedWordTone.wrong,
    );
  }
}
