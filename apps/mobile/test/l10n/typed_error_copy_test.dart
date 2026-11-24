import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit_failure.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/widgets/pix_deposit_failure_feedback.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg_error.dart';
import 'package:mooze_mobile/features/swap/presentation/helpers/peg_error_text.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/swap_controller.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/wallet_build_error.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/qr_generation_provider.dart';
import 'package:mooze_mobile/features/wallet/providers/receive_funds/receive_validation_controller.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_error_text.dart';
import 'package:mooze_mobile/shared/authentication/services/biometric_service.dart';

/// Text of the core, the wallet or a server that an error carries for the
/// logs. No copy on screen may contain it.
const _raw = 'RAW insufficient L-BTC for fees: http 503 SQLITE_BUSY';

/// Each typed error of the money screens shows its own text in the user's
/// language, an unknown one the generic text, and none shows the text of
/// the core, the wallet or a server.
void main() {
  final locales = AppLocalizations.supportedLocales;

  /// Runs [body] with a context in each supported language.
  Future<void> inEachLanguage(
    WidgetTester tester,
    void Function(BuildContext context, AppLocalizations t) body,
  ) async {
    for (final locale in locales) {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              body(context, AppLocalizations.of(context));
              return const SizedBox();
            },
          ),
        ),
      );
    }
  }

  void expectNoRaw(String shown) {
    expect(shown, isNot(contains('RAW')));
    expect(shown, isNot(contains('503')));
    expect(shown, isNot(contains('SQLITE')));
  }

  testWidgets('a wallet error shows the text of its type only', (tester) async {
    await inEachLanguage(tester, (context, t) {
      final expected = {
        WalletErrorType.insufficientFunds: t.wallet_errors_insufficient_funds,
        WalletErrorType.insufficientFeeAsset:
            t.wallet_errors_insufficient_fee_asset,
        WalletErrorType.invalidAddress: t.wallet_errors_invalid_address,
        WalletErrorType.networkError: t.wallet_errors_connection_failed,
        WalletErrorType.transactionFailed: t.wallet_errors_tx_cannot_finalize,
        WalletErrorType.invalidAmount: t.wallet_errors_invalid_amount,
        WalletErrorType.invalidAsset: t.wallet_errors_invalid_asset,
        WalletErrorType.connectionError: t.wallet_errors_connection,
        WalletErrorType.sdkError: t.wallet_errors_internal,
        WalletErrorType.submissionUnknown: t.wallet_errors_submission_unknown,
        WalletErrorType.feeLimitExceeded: t.wallet_errors_fee_changed,
        WalletErrorType.amountChanged: t.wallet_errors_amount_changed,
        WalletErrorType.draftStale: t.wallet_errors_draft_stale,
      };
      expect(expected.keys, containsAll(WalletErrorType.values));
      for (final MapEntry(key: type, value: text) in expected.entries) {
        final error = WalletError(type, _raw);
        expect(error.localize(context), text, reason: type.name);
        expect(error.localizeType(context), text, reason: type.name);
        expectNoRaw(error.localize(context));
        // The logs keep the detail.
        expect(error.description, contains(_raw));
      }
    });
  });

  testWidgets('a swap error shows the text of its code, never the upstream '
      'text', (tester) async {
    await inEachLanguage(tester, (context, t) {
      String shown(SwapErrorCode code) =>
          SwapError(code: code, rawMessage: _raw).localize(context);
      expect(shown(SwapErrorCode.noLiquidity), t.swap_no_liquidity_body);
      expect(shown(SwapErrorCode.utxoBusy), t.swap_error_processing);
      expect(shown(SwapErrorCode.noActiveQuote), t.swap_error_no_active_quote);
      expect(shown(SwapErrorCode.timeout), t.swap_error_timeout);
      expect(shown(SwapErrorCode.psetRejected), t.swap_error_pset_rejected);
      expect(shown(SwapErrorCode.outcomeUnknown), t.swap_unknown_body);
      expect(
        shown(SwapErrorCode.insufficientBalance),
        t.swap_insufficient_balance,
      );
      // SideSwap's or the core's own words: the generic text.
      expect(shown(SwapErrorCode.upstream), t.swap_error_unexpected);
      expect(shown(SwapErrorCode.unexpected), t.swap_error_unexpected);
      for (final code in SwapErrorCode.values) {
        expectNoRaw(shown(code));
      }
    });
  });

  testWidgets('a peg error shows the text of its variant, an unknown one '
      'the generic text', (tester) async {
    await inEachLanguage(tester, (context, t) {
      final expected = <PegError, String>{
        const PegInsufficientFunds(_raw): t.swap_insufficient_balance,
        const PegProviderRejected(_raw): t.peg_error_provider_rejected,
        const PegFeeUnavailable(): t.wallet_send_review_fee_unavailable,
        const PegWalletBusy(_raw): t.peg_error_wallet_busy,
        const PegUnknownOutcome(stage: 'core', detail: _raw):
            t.peg_unknown_body,
        const PegInvalidPayoutAddress(): t.wallet_send_error_address_invalid,
        const PegAddressMismatch(): t.peg_address_mismatch_body,
        // A lost connection to SideSwap is no copy of its own.
        const PegTransportFailure(_raw): t.peg_error_generic,
        const PegOrderNotFound(_raw): t.peg_error_generic,
        const PegWalletFailure(_raw): t.peg_error_generic,
        const PegCoreFailure(_raw): t.peg_error_generic,
      };
      for (final MapEntry(key: error, value: text) in expected.entries) {
        expect(pegErrorText(t, error), text, reason: '$error');
        expectNoRaw(pegErrorText(t, error));
      }
      final below = pegErrorText(
        t,
        const PegBelowMinimum(minimumSat: 25000, actualSat: 1000),
      );
      expect(below, contains('25'));
      expect(below, isNot(contains('1000')));
    });
  });

  testWidgets('a receive error shows the text of its code only', (
    tester,
  ) async {
    await inEachLanguage(tester, (context, t) {
      String shown(ReceiveErrorCode code) => ReceiveError(
        code: code,
        category: ReceiveErrorCategory.generation,
        detail: _raw,
      ).localize(context);
      expect(shown(ReceiveErrorCode.connection), t.receive_connection_error);
      expect(
        shown(ReceiveErrorCode.invalidAmount),
        t.wallet_errors_invalid_amount,
      );
      expect(
        shown(ReceiveErrorCode.invalidAsset),
        t.wallet_errors_invalid_asset,
      );
      expect(shown(ReceiveErrorCode.generationFailed), t.receive_qr_error);
      // From a wallet error or a thrown one, the core text stays out.
      expectNoRaw(
        ReceiveError.fromWalletError(
          const WalletError(WalletErrorType.invalidAmount, _raw),
        ).localize(context),
      );
      expectNoRaw(
        ReceiveError.fromException(StateError(_raw)).localize(context),
      );
      expect(
        ReceiveAmountError.pricesUnavailable.localize(t),
        t.receive_amount_error_prices_unavailable,
      );
      expect(
        ReceiveAmountError.invalid.localize(t),
        t.receive_amount_error_invalid,
      );
    });
  });

  testWidgets('a failed check of the send form shows its own text', (
    tester,
  ) async {
    await inEachLanguage(tester, (context, t) {
      String shown(SendValidationErrorCode code) => SendValidationError(
        code: code,
        category: SendValidationErrorCategory.unknown,
        params: const {'error': _raw},
      ).localize(context);
      expect(
        shown(SendValidationErrorCode.validationFailed),
        t.wallet_send_error_validation_failed,
      );
      expect(
        shown(SendValidationErrorCode.feeCalcFailed),
        t.wallet_send_error_fee_calc_failed,
      );
      expect(
        shown(SendValidationErrorCode.validateBalanceFees),
        t.wallet_send_error_validate_balance_fees,
      );
      expect(
        shown(SendValidationErrorCode.validateLimits),
        t.wallet_send_error_validate_limits,
      );
      for (final code in SendValidationErrorCode.values) {
        expectNoRaw(shown(code));
      }
    });
  });

  testWidgets('a failed Pix deposit request shows the copy of its code', (
    tester,
  ) async {
    await inEachLanguage(tester, (context, t) {
      expect(
        pixDepositFailureText(t, const PixDepositFailure.failed(_raw)),
        t.pix_deposit_create_failed,
      );
      expect(
        pixDepositFailureText(
          t,
          const PixDepositFailure(PixDepositErrorCode.timeout, message: _raw),
        ),
        t.pix_deposit_timeout,
      );
      expect(
        pixDepositFailureText(
          t,
          const PixDepositFailure(
            PixDepositErrorCode.outcomeUnknown,
            message: _raw,
          ),
        ),
        t.pix_deposit_create_failed,
      );
    });
  });

  testWidgets('a failed biometric prompt shows the copy of its code, never '
      'the platform text', (tester) async {
    await inEachLanguage(tester, (context, t) {
      String shown(String code) =>
          biometricErrorText(t, AuthError(code: code, message: _raw));
      for (final code in ['LockedOut', 'PermanentlyLockedOut', 'LOCKED_OUT']) {
        expect(shown(code), t.biometric_setup_locked, reason: code);
      }
      for (final code in [
        'NotAvailable',
        'NotEnrolled',
        'PasscodeNotSet',
        'NOT_AVAILABLE',
        'NO_DEVICE_CREDENTIAL',
      ]) {
        expect(shown(code), t.pin_biometric_unavailable, reason: code);
      }
      for (final code in ['UNKNOWN', 'BIOMETRIC_ERROR_7', 'BUSY']) {
        expect(shown(code), t.biometric_setup_failed, reason: code);
      }
    });
  });

  test('the wallet types a short balance by the texts of the core', () {
    expect(
      insufficientBalanceError(
        'wallet service failed on Liquid: insufficient L-BTC for fees: '
        'missing 120 sats',
      )?.type,
      WalletErrorType.insufficientFeeAsset,
    );
    for (final message in [
      'lwk buildAssetTx failed: InsufficientFunds',
      'Insufficient funds: 1000 sat available of 5000 sat needed',
      'not enough funds to pay',
      'Cannot pay the fee',
    ]) {
      expect(
        insufficientBalanceError(message)?.type,
        WalletErrorType.insufficientFunds,
        reason: message,
      );
    }
    expect(insufficientBalanceError('electrum: connection reset'), isNull);
  });
}
