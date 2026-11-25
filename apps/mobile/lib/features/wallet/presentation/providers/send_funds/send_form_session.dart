import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/send_funds/amount_field_send.dart';
import 'address_controller_provider.dart';
import 'address_provider.dart';
import 'amount_controller_provider.dart';
import 'amount_provider.dart';
import 'detected_amount_provider.dart';
import 'drain_provider.dart';
import 'fee_estimation_provider.dart';
import 'fee_speed_provider.dart';
import 'partially_signed_transaction_provider.dart';
import 'prepared_psbt_provider.dart';
import 'selected_asset_provider.dart';
import 'selected_network_provider.dart';
import 'send_validation_controller.dart';
import 'transaction_loading_provider.dart';

/// How much of the send form a reset clears.
enum SendFormResetScope {
  /// Everything: leaving the flow, or closing the success screen.
  all,

  /// The destination, the amount and what was built from them. The asset,
  /// the fee choice and the input unit stay. A new asset is chosen.
  destination,

  /// The amount, MAX and the built transaction. A payment request that
  /// changes the asset.
  amount,
}

/// Every provider that holds send-form state, by its declared name, with the
/// widest scope that does not clear it.
///
/// A completeness test scans `providers/send_funds/` and fails when a
/// provider is in neither this registry nor [notSendFormState], so a new
/// piece of form state cannot be forgotten by the reset.
final Map<String, (ProviderOrFamily, SendFormResetScope)> sendFormProviders = {
  // Amount: cleared by every scope.
  'amountStateProvider': (amountStateProvider, SendFormResetScope.amount),
  'maxSendRequestedProvider': (
    maxSendRequestedProvider,
    SendFormResetScope.amount,
  ),
  'preparedPsbtProvider': (preparedPsbtProvider, SendFormResetScope.amount),
  'psbtProvider': (psbtProvider, SendFormResetScope.amount),
  'drainTransactionProvider': (
    drainTransactionProvider,
    SendFormResetScope.amount,
  ),
  'transactionLoadingProvider': (
    transactionLoadingProvider,
    SendFormResetScope.amount,
  ),
  'transactionPreparationControllerProvider': (
    transactionPreparationControllerProvider,
    SendFormResetScope.amount,
  ),
  // Destination.
  'addressStateProvider': (addressStateProvider, SendFormResetScope.destination),
  'syncedAddressControllerProvider': (
    syncedAddressControllerProvider,
    SendFormResetScope.destination,
  ),
  'detectedAmountProvider': (
    detectedAmountProvider,
    SendFormResetScope.destination,
  ),
  'formattedAmountProvider': (
    formattedAmountProvider,
    SendFormResetScope.destination,
  ),
  'sendValidationControllerProvider': (
    sendValidationControllerProvider,
    SendFormResetScope.destination,
  ),
  // The whole form.
  'selectedAssetProvider': (selectedAssetProvider, SendFormResetScope.all),
  'selectedNetworkProvider': (selectedNetworkProvider, SendFormResetScope.all),
  'sendConversionTypeProvider': (
    sendConversionTypeProvider,
    SendFormResetScope.all,
  ),
  'feeSpeedProvider': (feeSpeedProvider, SendFormResetScope.all),
  'customFeeRateProvider': (customFeeRateProvider, SendFormResetScope.all),
  'feeEstimationProvider': (feeEstimationProvider, SendFormResetScope.all),
  'currentFeeEstimationProvider': (
    currentFeeEstimationProvider,
    SendFormResetScope.all,
  ),
  'bitcoinSendFeeRateProvider': (
    bitcoinSendFeeRateProvider,
    SendFormResetScope.all,
  ),
  'bitcoinSendFeeEstimateProvider': (
    bitcoinSendFeeEstimateProvider,
    SendFormResetScope.all,
  ),
};

/// Text controllers of the form, cleared rather than invalidated: the
/// fields hold them, and an invalidate would dispose them under the fields.
final Map<String, (Provider<TextEditingController>, SendFormResetScope)>
sendFormTextControllers = {
  'addressControllerProvider': (
    addressControllerProvider,
    SendFormResetScope.destination,
  ),
  'amountControllerProvider': (
    amountControllerProvider,
    SendFormResetScope.destination,
  ),
};

/// Providers of `providers/send_funds/` that hold no form state.
const Set<String> notSendFormState = {
  // Derived from form state that the reset clears; they recompute.
  'finalAmountProvider',
  'hasPreDefinedAmountProvider',
  'isDrainAvailableProvider',
  'isDrainTransactionProvider',
  'cleanAddressProvider',
  'paymentRequestProvider',
  'addressValidationProvider',
  'amountValidationProvider',
  // Pure functions of their argument.
  'amountDetectionProvider',
  'networkDetectionProvider',
  'clearAddressProvider',
  // Market and wallet data, not input.
  'selectedAssetBalanceProvider',
  'selectedAssetBalanceRawProvider',
  // A display preference that outlives one send.
  'amountDisplayModeProvider',
  // A service.
  'sendFundsOnboardingServiceProvider',
  // A fixed setting of the fee estimate, not input.
  'feeEstimateDebounceProvider',
};

/// The one place that resets the send form. Every exit from the send flow
/// and every new payment request goes through it, so no stale MAX, amount
/// or built transaction carries over into the next send.
void resetSendForm(
  WidgetRef ref, {
  SendFormResetScope scope = SendFormResetScope.all,
}) {
  bool covered(SendFormResetScope entry) => entry.index >= scope.index;

  // The controllers first: the synced address mirror is rebuilt from them.
  for (final (controller, entryScope) in sendFormTextControllers.values) {
    if (covered(entryScope)) ref.read(controller).clear();
  }
  for (final (provider, entryScope) in sendFormProviders.values) {
    if (covered(entryScope)) ref.invalidate(provider);
  }
}
