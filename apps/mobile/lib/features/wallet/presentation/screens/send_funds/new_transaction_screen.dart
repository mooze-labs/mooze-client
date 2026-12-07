import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/entry/cross_chain_send_options.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_indicator.dart';
import 'package:mooze_mobile/shared/connectivity/widgets/offline_price_info_overlay.dart';

import '../../providers/balance_provider.dart';
import '../../providers/send_funds/selected_asset_balance_provider.dart';
import '../../providers/send_funds/send_funds_onboarding_service_provider.dart';
import '../../widgets/send_funds/widgets.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_form_session.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/pending_operation_banner.dart';

/// The send form: asset, destination, amount, and fee speed.
///
/// The form is one column on the screen backdrop. The asset choice is the
/// only glass panel. The amount is the hero. The review button stays pinned
/// above the keyboard.
class NewTransactionScreen extends ConsumerStatefulWidget {
  const NewTransactionScreen({super.key});

  @override
  ConsumerState<NewTransactionScreen> createState() =>
      _NewTransactionScreenState();
}

class _NewTransactionScreenState extends ConsumerState<NewTransactionScreen> {
  bool _hasCheckedFirstTimeDialog = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkFirstTimeAccess();
      }
    });
  }

  Future<void> _checkFirstTimeAccess() async {
    if (_hasCheckedFirstTimeDialog) return;
    _hasCheckedFirstTimeDialog = true;

    final onboardingService = ref.read(sendFundsOnboardingServiceProvider);

    if (!onboardingService.hasSeenFirstTimeDialog() && mounted) {
      final router = GoRouter.of(context);
      final goToSwap = await LbtcDisclaimerSheet.show(context);

      if (!mounted) return;
      await onboardingService.markFirstTimeDialogAsSeen();
      if (goToSwap == true) {
        router.go('/swap');
      }
    }
  }

  void _clearProviders(WidgetRef ref) {
    Future.microtask(() {
      if (!mounted) return;
      resetSendForm(ref);

      // Balances are not form state; they refresh for the next visit.
      ref.invalidate(balanceProvider);
      ref.invalidate(selectedAssetBalanceProvider);
      ref.invalidate(selectedAssetBalanceRawProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    return PopScope(
      // The app bar back button pops the route, so this also clears the
      // form when the user leaves with it.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _clearProviders(ref);
      },
      child: AutoValidationListener(
        child: SendFlowScaffold(
          title: t.wallet_send_appbar_title,
          appBarActions: [
            const LbtcFeeInfoButton(),
            OfflineIndicator(
              onTap: () => OfflinePriceInfoOverlay.show(context),
            ),
            const SizedBox(width: 8),
          ],
          bottomAction: const ReviewButton(),
          children: const [
            PendingOperationBanner(kind: SpendKind.send),
            LbtcZeroBalanceBanner(),
            AssetSelectorWidget(),
            // USDT to another network: only for USDT, where available.
            CrossChainSendOptions(),
            SizedBox(height: 28),
            ClipboardAddressSuggestion(),
            AddressField(),
            NetworkIndicatorWidget(),
            SizedBox(height: 28),
            ConditionalAmountField(),
            DrainInfoWidget(),
            FeeSpeedSelectionWidget(),
            FeeEstimationWidget(),
            ValidationErrorsWidget(),
          ],
        ),
      ),
    );
  }
}
