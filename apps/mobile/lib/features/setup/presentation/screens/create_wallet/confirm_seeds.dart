import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Left;
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show loggerProvider;
import 'package:mooze_mobile/features/setup/domain/seed_check.dart';
import 'package:mooze_mobile/features/setup/presentation/widgets/phrase_save_failed.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/selected_words_row.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/title_and_subtitle_create_wallet.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/word_grid_selector.dart';
import 'package:mooze_mobile/features/wallet/data/storage/balance_snapshot_storage.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_id_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/log_redaction.dart';
import 'package:mooze_mobile/shared/widgets/app_snackbar.dart';
import 'package:mooze_mobile/shared/key_management/providers.dart';
import 'package:mooze_mobile/shared/widgets/backdrop_page_scaffold.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/shared/authentication/providers.dart';

class ConfirmMnemonicScreen extends ConsumerStatefulWidget {
  const ConfirmMnemonicScreen({super.key});

  @override
  ConsumerState<ConfirmMnemonicScreen> createState() =>
      _ConfirmMnemonicScreenState();
}

class _ConfirmMnemonicScreenState extends ConsumerState<ConfirmMnemonicScreen> {
  String? _mnemonic;
  late List<String> words;
  late SeedCheck check;
  final Random random = Random();
  bool _isLoading = true;
  bool _hasValidData = false;

  /// The phrase is being saved.
  bool _saving = false;

  /// The word chosen for each asked position, as its index in the grid: a
  /// repeated word can show more than once there.
  Map<int, int> chosen = {};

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
    // one. The check stays the same, so the chosen words keep their slots.
    if (mnemonic == _mnemonic) return;
    _mnemonic = mnemonic;
    words = mnemonic.split(" ");
    check = SeedCheck.create(words, random);
    chosen = {};

    setState(() {
      _isLoading = false;
      _hasValidData = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final back = BackButton(onPressed: () => context.pop());
    if (_isLoading || !_hasValidData) {
      return BackdropPageScaffold(
        title: t.setup_confirm_seed_appbar,
        leading: back,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    // The twelve words fit the page, so the page scrolls as a whole only
    // with large text, and the confirm button stays pinned.
    return BackdropPageScaffold(
      title: t.setup_confirm_seed_appbar,
      leading: back,
      bottomAction: PrimaryButton(
        text: t.common_confirm,
        onPressed: _confirm,
        isEnabled: _canConfirm(),
        isLoading: _saving,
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
            TitleAndSubtitleCreateWallet(
              title: t.setup_confirm_seed_title,
              highlighted: t.setup_confirm_seed_highlight,
              subtitle: t.setup_confirm_seed_subtitle,
            ),
            const SizedBox(height: 24),
            SelectedWordsRow(
              positions: check.positions,
              selectedWords: {
                for (final MapEntry(key: position, value: index)
                    in chosen.entries)
                  position: check.choices[index],
              },
            ),
            const SizedBox(height: 20),
            GlassPanel(
              padding: const EdgeInsets.all(12),
              child: WordSelectionGrid(
                shuffledWords: check.choices,
                onWordSelected: _selectWord,
                getWordPosition: _getWordPosition,
              ),
            ),
          ],
        ),
      ),
    );
  }

  int? _getWordPosition(int index) {
    for (var entry in chosen.entries) {
      if (entry.value == index) {
        return entry.key;
      }
    }
    return null;
  }

  void _selectWord(int index) {
    setState(() {
      if (chosen.containsValue(index)) {
        chosen.removeWhere((key, value) => value == index);
        return;
      }

      for (int position in check.positions) {
        if (!chosen.containsKey(position)) {
          chosen[position] = index;
          break;
        }
      }
    });
  }

  bool _canConfirm() {
    return chosen.length == check.positions.length;
  }

  void _confirm() async {
    // A tap while the phrase is saved would save it twice and open the PIN
    // twice.
    if (_saving) return;
    if (!check.accepts(chosen)) {
      AppSnackBar.error(
        context,
        AppLocalizations.of(context).setup_confirm_seed_error,
      );
      return;
    }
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
        .saveMnemonic(words.join(" "))
        .run();
    if (saved case Left(value: final reason)) {
      // A PIN set now would guard a wallet that is not stored. The chosen
      // words stay, so the retry saves the same phrase.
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
      chosen.clear();
      // The error of a failed try must not stay over the PIN step.
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      context.push("/setup/pin/new");
    }
  }
}
