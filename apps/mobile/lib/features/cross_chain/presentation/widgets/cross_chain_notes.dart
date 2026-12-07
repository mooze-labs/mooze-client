import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/motion.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// One line of [CrossChainNotes]: an icon and a short text. A warning shows
/// its icon in the warning color and its text in full strength; the shape
/// of the icon tells it apart too, so the color is never the only sign.
class CrossChainNote {
  const CrossChainNote({
    required this.icon,
    required this.text,
    this.warning = false,
    this.key,
  });

  final PixIconData icon;
  final String text;
  final bool warning;
  final Key? key;
}

/// The notes of a cross-chain screen at the foot of a panel, closed at
/// first so the screen stays short.
///
/// The [title] stays in view either way, with the warning icon, so the
/// main point of the notes is never hidden: it says what to check. A tap
/// opens the [notes] under it, with a chevron that turns; opened at the
/// foot of a page, they grow under the bottom action, so the page scrolls
/// to show them once they finished growing. Screen readers hear whether
/// the notes are open.
class CrossChainNotes extends StatefulWidget {
  const CrossChainNotes({
    super.key,
    required this.title,
    required this.notes,
    this.bodyKey,
  });

  final String title;
  final List<CrossChainNote> notes;

  /// Key of the opened notes, for tests.
  final Key? bodyKey;

  @override
  State<CrossChainNotes> createState() => _CrossChainNotesState();
}

class _CrossChainNotesState extends State<CrossChainNotes> {
  bool _open = false;

  void _toggle() {
    setState(() => _open = !_open);
    if (!_open) return;
    Future.delayed(Motion.of(context, Motion.durationEmphasis), () {
      if (!mounted || !_open) return;
      Scrollable.ensureVisible(
        context,
        duration: Motion.of(context, Motion.durationBase),
        curve: Motion.curveMove,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final warning = pixToneColor(context, PixTone.warning);
    final muted = context.colors.textSecondary;
    final lineStyle = context.textTheme.bodySmall?.copyWith(height: 1.4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          hint: _open
              ? t.cross_chain_common_notes_hide
              : t.cross_chain_common_notes_show,
          child: InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                children: [
                  PixIcon(PixIcons.warning, size: 16, color: warning),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ExcludeSemantics(
                    child: AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: Motion.of(context, Motion.durationBase),
                      curve: Motion.curveMove,
                      child: PixIcon(
                        PixIcons.chevronDown,
                        size: 18,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SizeFadeSwitcher(
          child: _open
              ? Padding(
                  key:
                      widget.bodyKey ??
                      const ValueKey('cross_chain_notes_open'),
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, note) in widget.notes.indexed)
                        Padding(
                          key: note.key,
                          padding: EdgeInsets.only(top: i == 0 ? 2 : 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: PixIcon(
                                  note.icon,
                                  size: 16,
                                  color: note.warning ? warning : muted,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  note.text,
                                  style: lineStyle?.copyWith(
                                    color: note.warning
                                        ? context.colors.textPrimary
                                        : muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                )
              : const SizedBox(
                  key: ValueKey('cross_chain_notes_closed'),
                  width: double.infinity,
                ),
        ),
      ],
    );
  }
}
