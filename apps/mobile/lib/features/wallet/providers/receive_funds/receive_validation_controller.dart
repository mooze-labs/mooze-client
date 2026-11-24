import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/selected_receive_network_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/receive_funds/asset_selector_receive.dart';
import 'package:mooze_mobile/shared/prices/providers/conversion_quote_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';

enum AmountDisplayMode { fiat, bitcoin, selectedAsset }

/// Why the amount of a receive is not valid. The field shows the copy of the
/// code; the cause stays out of the screen.
enum ReceiveAmountError {
  /// A fiat amount, or one of another asset, has no fresh quote to convert.
  pricesUnavailable,

  /// The check failed for another reason.
  invalid;

  String localize(AppLocalizations t) => switch (this) {
    ReceiveAmountError.pricesUnavailable =>
      t.receive_amount_error_prices_unavailable,
    ReceiveAmountError.invalid => t.receive_amount_error_invalid,
  };
}

/// No fresh quote converts the amount.
class _PricesUnavailable implements Exception {
  const _PricesUnavailable();
}

class ReceiveValidationState {
  final ReceiveAmountError? amountError;
  final bool isValid;
  final bool isLoading;
  final double? amountValue;
  final Asset? selectedAsset;
  final NetworkType? selectedNetwork;

  const ReceiveValidationState({
    this.amountError,
    this.isValid = false,
    this.isLoading = false,
    this.amountValue,
    this.selectedAsset,
    this.selectedNetwork,
  });

  ReceiveValidationState copyWith({
    ReceiveAmountError? amountError,
    bool? isValid,
    bool? isLoading,
    double? amountValue,
    Asset? selectedAsset,
    NetworkType? selectedNetwork,
  }) {
    return ReceiveValidationState(
      amountError: amountError,
      isValid: isValid ?? this.isValid,
      isLoading: isLoading ?? this.isLoading,
      amountValue: amountValue ?? this.amountValue,
      selectedAsset: selectedAsset ?? this.selectedAsset,
      selectedNetwork: selectedNetwork ?? this.selectedNetwork,
    );
  }
}

class ReceiveValidationController
    extends StateNotifier<ReceiveValidationState> {
  ReceiveValidationController(this.ref)
    : super(const ReceiveValidationState()) {
    _initializeValidation();
  }

  final Ref ref;

  void _initializeValidation() async {
    await Future.delayed(Duration.zero);

    final asset = ref.read(selectedReceiveAssetProvider);
    final network = ref.read(selectedReceiveNetworkProvider);

    if (asset != null && network != null) {
      await _performInitialValidation(asset, network);
    }
  }

  Future<void> _performInitialValidation(
    Asset asset,
    NetworkType network,
  ) async {
    try {
      if (network == NetworkType.liquid) {
        state = state.copyWith(
          selectedAsset: asset,
          selectedNetwork: network,
          isValid: true,
          amountError: null,
        );
        return;
      }

      final isValid = await _checkIfValid(
        state.amountValue,
        asset,
        network,
        AmountDisplayMode.bitcoin,
      );

      state = state.copyWith(
        selectedAsset: asset,
        selectedNetwork: network,
        isValid: isValid,
      );
    } catch (e, st) {
      // The form keeps its last selection and validity: nothing is
      // requested from it until a valid amount is in.
      AppLoggerService().caught(
        'ReceiveValidation',
        'asset change not validated',
        e,
        stackTrace: st,
      );
    }
  }

  void validateAmount(
    double? amount, [
    AmountDisplayMode displayMode = AmountDisplayMode.bitcoin,
  ]) async {
    final asset = ref.read(selectedReceiveAssetProvider);
    final network = ref.read(selectedReceiveNetworkProvider);

    try {
      if (network == NetworkType.bitcoin) {
        // Sem validações pois é onchain
      } else if (amount != null) {
        // Throws without fresh quotes: the catch below says so.
        await _convertToBitcoin(amount, displayMode);
      }

      final isFormValid = await _checkIfValid(
        amount,
        asset,
        network,
        displayMode,
      );

      state = state.copyWith(
        amountValue: amount,
        amountError: null,
        isValid: isFormValid,
      );
    } catch (e) {
      state = state.copyWith(
        amountValue: amount,
        amountError:
            e is _PricesUnavailable
                ? ReceiveAmountError.pricesUnavailable
                : ReceiveAmountError.invalid,
        isValid: false,
      );
    }
  }

  /// [amount] in BTC. A fiat amount, or an amount of another asset,
  /// converts only with quotes at most five minutes old in the current
  /// currency; otherwise the prices are unavailable.
  Future<double> _convertToBitcoin(
    double amount,
    AmountDisplayMode displayMode,
  ) async {
    final selectedAsset = ref.read(selectedReceiveAssetProvider);
    if (displayMode == AmountDisplayMode.bitcoin) return amount;
    if (displayMode == AmountDisplayMode.selectedAsset &&
        selectedAsset == Asset.btc) {
      return amount;
    }

    await ref.read(priceQuotesProvider.notifier).waitFirstReady();
    final btcPrice = ref.read(conversionQuoteProvider(Asset.btc)).price;
    if (btcPrice == null) throw const _PricesUnavailable();
    if (displayMode == AmountDisplayMode.fiat) return amount / btcPrice;

    if (selectedAsset == null) throw const _PricesUnavailable();
    final assetPrice = ref.read(conversionQuoteProvider(selectedAsset)).price;
    if (assetPrice == null) throw const _PricesUnavailable();
    return amount * assetPrice / btcPrice;
  }

  void validateAsset(Asset? asset) async {
    final network = ref.read(selectedReceiveNetworkProvider);
    final amount = state.amountValue;

    final isValid = await _checkIfValid(
      amount,
      asset,
      network,
      AmountDisplayMode.bitcoin,
    );

    state = state.copyWith(selectedAsset: asset, isValid: isValid);

    if (network == NetworkType.liquid && asset != null) {
      state = state.copyWith(isValid: true);
    }
  }

  void validateNetwork(NetworkType? network) async {
    final asset = state.selectedAsset;
    final amount = state.amountValue;

    final isValid = await _checkIfValid(
      amount,
      asset,
      network,
      AmountDisplayMode.bitcoin,
    );

    state = state.copyWith(selectedNetwork: network, isValid: isValid);

    if (network == NetworkType.liquid && asset != null) {
      state = state.copyWith(isValid: true, amountError: null);
    }
  }

  Future<bool> _checkIfValid(
    double? amount,
    Asset? asset,
    NetworkType? network, [
    AmountDisplayMode displayMode = AmountDisplayMode.bitcoin,
  ]) async {
    try {
      if (asset == null) return false;

      if (network == null) return false;

      if (network == NetworkType.bitcoin) {
        return true;
      }

      if (network == NetworkType.liquid) {
        return true;
      }

      return true;
    } catch (e, st) {
      // Invalid until proven valid.
      AppLoggerService().caught(
        'ReceiveValidation',
        'amount check threw',
        e,
        stackTrace: st,
      );
      return false;
    }
  }

  void reset() {
    state = const ReceiveValidationState();
  }
}

final receiveValidationControllerProvider =
    StateNotifierProvider<ReceiveValidationController, ReceiveValidationState>(
      (ref) => ReceiveValidationController(ref),
    );
