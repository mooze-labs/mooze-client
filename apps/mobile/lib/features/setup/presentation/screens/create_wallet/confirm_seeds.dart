import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Left;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show loggerProvider;
import 'package:mooze_mobile/features/setup/domain/seed_check.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_options.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_phrase.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_progress.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/phrase_save_failed.dart';
import 'package:mooze_mobile/features/wallet/data/storage/balance_snapshot_storage.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/log_redaction.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';
import 'package:mooze_mobile/shared/key_management/providers.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/motion.dart';

/// The word that the check of a new phrase found wrong. The check pops
/// with it, back to the phrase, which points the user to that word.
class SeedCheckMiss {
  const SeedCheckMiss(this.position);

  /// The position of the word in the phrase, from 1.
  final int position;
}

/// Checks that the user wrote down the new recovery phrase, a group of
/// words at a time, then saves it and opens the first PIN.
///
/// Each step shows the next [SeedCheck.group] words of the phrase with one
/// of them blank, and offers a few words for it: three steps for 12 words,
/// six for 24. A right word fills the blank and moves to the next group. A
/// wrong word goes back to the whole phrase, to check the written copy; the
/// next try asks other words.
class ConfirmMnemonicScreen extends ConsumerStatefulWidget {
  const ConfirmMnemonicScreen({super.key});

  @override
  ConsumerState<ConfirmMnemonicScreen> createState() =>
      _ConfirmMnemonicScreenState();
}

class _ConfirmMnemonicScreenState extends ConsumerState<ConfirmMnemonicScreen> {
  String? _mnemonic;
  late List<String> _words;
  late SeedCheck _check;
  final Random _random = Random();
  bool _hasValidData = false;

  /// The step on screen, from 0; [SeedCheck.steps] once every word is
  /// right.
  int _step = 0;

  /// The word picked at this step, while its answer shows.
  String? _picked;
  bool _pickedRight = false;

  /// The wait before the next step, or before the way back to the phrase.
  Timer? _hold;

  /// The phrase is being saved.
  bool _saving = false;

  /// How long a right word shows before the next step. It is a pause to
  /// see the answer, not an animation, so reduced motion keeps it.
  static const Duration _rightHold = Motion.durationSlow;

  /// How long a wrong word shows before the way back to the phrase: longer
  /// than a right one, so the user sees which word was wrong.
  static const Duration _wrongHold = Durations.long4;

  bool get _done => _step >= _check.steps;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final mnemonic = GoRouterState.of(context).extra as String?;

    if (mnemonic == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        context.go("/setup/create-wallet/configure-seeds");
      });
      return;
    }

    // Dependencies change again, for example when a route opens over this
    // one. The check stays the same, so the user keeps their place.
    if (mnemonic == _mnemonic) return;
    _mnemonic = mnemonic;
    _words = mnemonic.split(" ");
    _check = SeedCheck.create(_words, _random);
    _hold?.cancel();
    setState(() {
      _step = 0;
      _picked = null;
      _hasValidData = true;
    });
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final back = BackButton(onPressed: () => context.pop());
    if (!_hasValidData) {
      return BackdropPageScaffold(
        title: t.setup_confirm_seed_appbar,
        leading: back,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final switchDuration = Motion.of(context, Motion.durationBase);
    final position = _done ? null : _check.positions[_step];
    // Once every word is right, the last group stays, all filled in.
    final group = _done ? _check.steps - 1 : _step;

    // The words scroll under the header when they do not fit, as with large
    // text; the words to pick stay pinned at the bottom, under the thumb.
    return BackdropPageScaffold(
      title: t.setup_confirm_seed_appbar,
      leading: back,
      bottomAction: AnimatedSwitcher(
        duration: switchDuration,
        switchInCurve: Motion.curveEnter,
        switchOutCurve: Motion.curveExit,
        child: _done
            ? PrimaryButton(
                key: const ValueKey('confirm'),
                text: t.common_confirm,
                onPressed: _confirm,
                isLoading: _saving,
              )
            : GlassPanel(
                key: ValueKey(_step),
                padding: const EdgeInsets.all(12),
                child: SeedCheckOptions(
                  words: _check.choices[_step],
                  picked: _picked,
                  pickedRight: _pickedRight,
                  onPick: _pick,
                ),
              ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          BackdropPageScaffold.gutter,
          8,
          BackdropPageScaffold.gutter,
          16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SeedCheckProgress(step: _step, total: _check.steps),
            const SizedBox(height: 20),
            AnimatedSwitcher(
              duration: switchDuration,
              switchInCurve: Motion.curveEnter,
              switchOutCurve: Motion.curveExit,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topLeft,
                children: [...previous, if (current != null) current],
              ),
              child: KeyedSubtree(
                key: ValueKey(_step),
                child: position == null
                    ? TitleAndSubtitleCreateWallet(
                        title: t.setup_confirm_seed_done_title,
                        highlighted: t.setup_confirm_seed_done_highlight,
                        subtitle: t.setup_confirm_seed_done_subtitle,
                      )
                    : TitleAndSubtitleCreateWallet(
                        title: t.setup_confirm_seed_question,
                        highlighted: t.setup_confirm_seed_question_position(
                          position,
                        ),
                        subtitle: t.setup_confirm_seed_question_subtitle,
                      ),
              ),
            ),
            const SizedBox(height: 20),
            GlassPanel(
              padding: const EdgeInsets.all(12),
              // The next group comes in from the side, as the next page of
              // the written copy.
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.durationEmphasis),
                switchInCurve: Motion.curveEnter,
                switchOutCurve: Motion.curveExit,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, if (current != null) current],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: const Offset(0.08, 0),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: SeedCheckPhrase(
                  key: ValueKey(group),
                  words: _words,
                  shown: _check.shown(group),
                  blank: position,
                  picked: _picked,
                  pickedRight: _pickedRight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _pick(String word) {
    if (_picked != null || _done) return;
    final right = _check.accepts(_step, word);
    setState(() {
      _picked = word;
      _pickedRight = right;
    });
    if (right) {
      HapticFeedback.selectionClick();
      _announce(AppLocalizations.of(context).setup_confirm_seed_right);
      _hold = Timer(_rightHold, _next);
    } else {
      // A wrong word is felt as well as seen, with or without motion. The
      // phrase screen tells which word, once the user is back on it.
      HapticFeedback.heavyImpact();
      _hold = Timer(_wrongHold, _backToPhrase);
    }
  }

  void _next() {
    if (!mounted) return;
    setState(() {
      _step++;
      _picked = null;
      _pickedRight = false;
    });
    if (_done) _confirm();
  }

  void _backToPhrase() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop(SeedCheckMiss(_check.positions[_step]));
      return;
    }
    // Opened without the phrase under it: open the phrase, so a wrong word
    // never leaves the user without a way on.
    context.go("/setup/create-wallet/display-seeds", extra: _mnemonic);
  }

  void _announce(String message) {
    SemanticsService.sendAnnouncement(
      View.of(context),
      message,
      Directionality.of(context),
    );
  }

  void _confirm() async {
    // A tap while the phrase is saved would save it twice and open the PIN
    // twice.
    if (_saving || !_done) return;
    setState(() => _saving = true);
    try {
      await _save();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    final logger = ref.read(loggerProvider);
    // A PIN left by a previous wallet would block the first PIN of this
    // one: the PIN store writes an initial PIN only while none is stored.
    // The import flow drops it in its pre-import hooks; creating a wallet
    // replaces the phrase the same way.
    await ref.read(pinServiceProvider).deletePin().run();
    final saved = await ref
        .read(mnemonicStoreProvider)
        .saveMnemonic(_words.join(" "))
        .run();
    if (saved case Left(value: final reason)) {
      // A PIN set now would guard a wallet that is not stored. The check
      // stays answered, so the retry saves the same phrase.
      logger.warn('wallet.create.save_failed', {
        'reason': redactUntrustedText(reason),
      });
      if (mounted) showPhraseSaveFailed(context, onRetry: _confirm);
      return;
    }
    // The core reads the new mnemonic on the next auth call.
    await ref.read(sessionManagerServiceProvider).resetIdentity().run();

    // A brand-new wallet must start from an empty balance state. Wipe any
    // persisted snapshot (defence-in-depth — the create flow is reachable
    // after a delete) and force the walletId to regenerate so the cache-
    // first balance provider re-binds to a fresh, empty namespace.
    await SharedPreferencesBalanceSnapshotStore().clearAll();
    ref.read(walletEpochProvider.notifier).bump();
    ref.invalidate(walletIdProvider);
    ref.invalidate(allBalancesProvider);

    if (mounted) {
      ref.read(analyticsSetupMethodProvider.notifier).state = 'create';
      // The error of a failed try must not stay over the PIN step.
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      context.push("/setup/pin/new");
    }
  }
}
