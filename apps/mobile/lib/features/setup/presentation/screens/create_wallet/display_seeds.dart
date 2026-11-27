import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/confirm_seeds.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/import_wallet/widgets/import_status_note.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/themes/motion.dart';

import 'widgets.dart';

/// Shows the new recovery phrase before its confirmation.
///
/// It has the layout of the phrase in the settings: the words in one glass
/// panel on the backdrop, blurred until tapped, and the next step pinned at
/// the bottom.
///
/// A confirmation that found a wrong word comes back here: a note names
/// the word and the grid marks it, so the user checks their written copy
/// against it.
class DisplaySeedsScreen extends ConsumerStatefulWidget {
  const DisplaySeedsScreen({super.key, required this.mnemonic});

  final String mnemonic;

  @override
  ConsumerState<DisplaySeedsScreen> createState() => _DisplaySeedsScreenState();
}

class _DisplaySeedsScreenState extends ConsumerState<DisplaySeedsScreen> {
  final _reveal = SeedRevealController();

  /// The position of the word the last confirmation found wrong, from 1.
  int? _missed;

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);

    if (widget.mnemonic.isEmpty) {
      _redirectToConfigureSeeds(context);
      return BackdropPageScaffold(
        title: t.seed_screen_title,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return BackdropPageScaffold(
      title: t.seed_screen_title,
      leading: BackButton(onPressed: () => context.pop()),
      bottomAction: PrimaryButton(
        text: t.seed_confirm_phrase,
        onPressed: () => _goToConfirmSeeds(context),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              BackdropPageScaffold.gutter,
              16,
              BackdropPageScaffold.gutter,
              0,
            ),
            child: TitleAndSubtitleCreateWallet(
              title: t.seed_words_of,
              highlighted: t.seed_recovery_word,
              subtitle: t.seed_save_warning,
            ),
          ),
          // The note and the panel fit the words, and scroll together only
          // when they do not fit, as with large text. The side margins sit
          // inside the scroll, so the shadow of the glass is not cut.
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                BackdropPageScaffold.gutter,
                20,
                BackdropPageScaffold.gutter,
                8,
              ),
              child: Column(
                children: [
                  SizeFadeSwitcher(
                    duration: Motion.durationBase,
                    child: switch (_missed) {
                      null => const SizedBox(
                        key: ValueKey('no-miss'),
                        width: double.infinity,
                      ),
                      final missed => Padding(
                        key: ValueKey(missed),
                        padding: const EdgeInsets.only(bottom: 16),
                        child: ImportStatusNote(
                          tone: ImportStatusTone.warning,
                          text: t.setup_confirm_seed_missed(missed),
                        ),
                      ),
                    },
                  ),
                  GlassPanel(
                    padding: const EdgeInsets.all(12),
                    child: SeedReveal(
                      controller: _reveal,
                      placeholder: MnemonicGridDisplay.masked(
                        widget.mnemonic,
                        highlight: _missed,
                      ),
                      child: MnemonicGridDisplay(
                        mnemonic: widget.mnemonic,
                        highlight: _missed,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _redirectToConfigureSeeds(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.go("/setup/create-wallet/configure-seeds");
    });
  }

  Future<void> _goToConfirmSeeds(BuildContext context) async {
    final t = AppLocalizations.of(context);
    final view = View.of(context);
    final direction = Directionality.of(context);
    final miss = await context.push<SeedCheckMiss>(
      "/setup/create-wallet/confirm-seeds",
      extra: widget.mnemonic,
    );
    if (!mounted) return;
    // A way back without a miss, such as the back button, clears the last
    // one: the next try asks other words.
    setState(() => _missed = miss?.position);
    if (miss != null) {
      SemanticsService.sendAnnouncement(
        view,
        t.setup_confirm_seed_missed(miss.position),
        direction,
      );
    }
  }
}
