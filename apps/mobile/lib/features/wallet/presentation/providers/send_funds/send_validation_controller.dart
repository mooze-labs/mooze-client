import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import '../balance_provider.dart';
import 'selected_asset_provider.dart';
import 'amount_provider.dart';
import 'clean_address_provider.dart';
import 'network_detection_provider.dart';
import 'payment_request_provider.dart';
import 'qr_validation_service.dart';
import 'selected_asset_balance_provider.dart';
import 'fee_estimation_provider.dart';
import 'drain_provider.dart';

enum SendValidationErrorCategory {
  address,
  network,
  amount,
  balance,
  fee,
  limits,
  unknown,
}

enum SendValidationErrorCode {
  addressRequired,
  addressInvalid,

  /// The destination is a payment request the wallet cannot pay as asked
  /// (Lightning, an unsupported asset or requirement, an invalid amount).
  /// `params['reason']` holds its [QrValidationErrorCode].
  paymentRequestRefused,
  assetLiquidOnly,
  liquidOnly,
  amountPositive,
  balanceCheck,
  insufficientBalance,
  addressUnrecognized,
  selfTransfer,
  pendingPayments,
  validationFailed,
  amountExceedsBalance,
  insufficientWithFees,

  /// A token send (USDt, DePix) whose L-BTC balance does not cover the
  /// network fee. The token balance may cover the amount.
  /// `params['asset']` holds the ticker of the token.
  insufficientLbtcForFee,
  feeCalcFailed,
  validateBalanceFees,
  minUsdt,
  minDepix,

  /// A Bitcoin amount below the dust limit of the destination's address
  /// type: nodes do not relay such an output. `params['minimum']` holds the
  /// limit in sats.
  belowDustLimit,
  validateLimits;

  /// The error only says that a field is still empty: nothing the user
  /// entered is wrong. The form does not show it, so a new form does not
  /// open in red. The review button stays off until the field is filled.
  bool get isMissingInput => this == addressRequired || this == amountPositive;
}

class SendValidationError {
  final SendValidationErrorCode code;
  final SendValidationErrorCategory category;
  final Map<String, Object?> params;

  const SendValidationError({
    required this.code,
    required this.category,
    this.params = const {},
  });

  String localize(BuildContext context) {
    final t = AppLocalizations.of(context);
    switch (code) {
      case SendValidationErrorCode.addressRequired:
        return t.wallet_send_error_address_required;
      case SendValidationErrorCode.addressInvalid:
        return t.wallet_send_error_address_invalid;
      case SendValidationErrorCode.paymentRequestRefused:
        final reason = params['reason'];
        return reason is QrValidationErrorCode
            ? QrValidationResult.invalid(reason).localize(context)
            : t.wallet_send_error_address_invalid;
      case SendValidationErrorCode.assetLiquidOnly:
        return t.wallet_send_error_asset_liquid_only(
          params['asset'] as String? ?? '',
        );
      case SendValidationErrorCode.liquidOnly:
        return t.wallet_send_error_liquid_only;
      case SendValidationErrorCode.amountPositive:
        return t.wallet_send_error_amount_positive;
      case SendValidationErrorCode.balanceCheck:
        return t.wallet_send_error_balance_check;
      case SendValidationErrorCode.insufficientBalance:
        return t.wallet_send_error_insufficient_balance;
      case SendValidationErrorCode.addressUnrecognized:
        return t.wallet_send_error_address_unrecognized;
      case SendValidationErrorCode.selfTransfer:
        return t.wallet_send_error_self_transfer;
      case SendValidationErrorCode.pendingPayments:
        return t.wallet_send_error_pending_payments;
      case SendValidationErrorCode.validationFailed:
        return t.wallet_send_error_validation_failed;
      case SendValidationErrorCode.amountExceedsBalance:
        return t.wallet_send_error_amount_exceeds_balance;
      case SendValidationErrorCode.insufficientWithFees:
        return t.wallet_send_error_insufficient_with_fees(
          params['total']?.toString() ?? '',
          params['amount']?.toString() ?? '',
          params['fee']?.toString() ?? '',
          params['satText'] as String? ?? '',
          params['balance']?.toString() ?? '',
        );
      case SendValidationErrorCode.insufficientLbtcForFee:
        return t.wallet_send_error_insufficient_lbtc_fee(
          params['asset'] as String? ?? '',
        );
      case SendValidationErrorCode.feeCalcFailed:
        return t.wallet_send_error_fee_calc_failed;
      case SendValidationErrorCode.validateBalanceFees:
        return t.wallet_send_error_validate_balance_fees;
      case SendValidationErrorCode.minUsdt:
        return t.wallet_send_error_min_usdt;
      case SendValidationErrorCode.minDepix:
        return t.wallet_send_error_min_depix;
      case SendValidationErrorCode.belowDustLimit:
        return t.wallet_send_error_below_dust_limit(
          params['minimum']?.toString() ?? '',
        );
      case SendValidationErrorCode.validateLimits:
        return t.wallet_send_error_validate_limits;
    }
  }

  @override
  String toString() => '${category.name}:${code.name}';
}

class SendValidationController extends StateNotifier<SendValidationState> {
  final Ref ref;
  final _log = AppLoggerService();

  static const _tag = 'SendValidation';

  SendValidationController(this.ref) : super(const SendValidationState());

  /// The latest check. A check waits for the balance and for the fee the
  /// core builds, seconds on a phone, while the user keeps editing: one
  /// that a newer check replaced meanwhile drops its verdict, which is
  /// about inputs that are gone.
  int _latestRun = 0;

  /// True when check [run] must not write its verdict: a newer check
  /// replaced it, or the form closed while it waited.
  bool _superseded(int run) => !mounted || run != _latestRun;

  /// The error of a destination the parser refused ([error]). A request
  /// that cannot be paid as asked says why, as a scan or a paste of it does
  /// (Lightning has its own message); anything else is an invalid address.
  static SendValidationError _refusedDestination(QrValidationErrorCode error) {
    return switch (error) {
      QrValidationErrorCode.empty ||
      QrValidationErrorCode.unrecognized ||
      QrValidationErrorCode.bitcoinInvalid ||
      QrValidationErrorCode.liquidInvalid => const SendValidationError(
        code: SendValidationErrorCode.addressInvalid,
        category: SendValidationErrorCategory.address,
      ),
      _ => SendValidationError(
        code: SendValidationErrorCode.paymentRequestRefused,
        category: SendValidationErrorCategory.address,
        params: {'reason': error},
      ),
    };
  }

  /// A token (USDt, DePix) pays its network fee in L-BTC. Its amount comes
  /// out of the token balance and its fee out of the L-BTC balance: the two
  /// are checked apart and never added up.
  static bool _paysFeeInLbtc(Asset asset) =>
      asset != Asset.btc && asset != Asset.lbtc;

  static SendValidationError _lbtcFeeError(Asset asset) => SendValidationError(
    code: SendValidationErrorCode.insufficientLbtcForFee,
    category: SendValidationErrorCategory.balance,
    params: {'asset': asset.ticker},
  );

  /// True when [lbtcBalance] cannot pay the fee of a token send: the core
  /// said so, the fee it built is above the balance, or there is no L-BTC
  /// at all (a Liquid fee is never zero). An unknown balance is no proof.
  static bool _lbtcShortForFee(FeeEstimation fee, BigInt? lbtcBalance) {
    // A PayJoin: SideSwap's L-BTC pays the fee, for a fee in the token.
    if (fee.paysFeeInAsset) return false;
    if (fee.errorMessage == FeeEstimation.insufficientFeeAsset) return true;
    if (lbtcBalance == null) return false;
    if (fee.isValid) return fee.fees > lbtcBalance;
    return lbtcBalance <= BigInt.zero;
  }

  /// The L-BTC balance, or null when it cannot be read.
  Future<BigInt?> _lbtcBalance() async {
    final result = await ref.read(balanceProvider(Asset.lbtc).future);
    return result.toNullable();
  }

  /// Adds the L-BTC error of a token send whose fee the L-BTC balance does
  /// not cover.
  void _checkLbtcForFee(
    Asset asset,
    FeeEstimation fee,
    BigInt? lbtcBalance,
    List<SendValidationError> errors,
  ) {
    if (!_lbtcShortForFee(fee, lbtcBalance)) return;
    _log.warning(
      _tag,
      'L-BTC balance does not cover the network fee of the ${asset.ticker} send',
    );
    errors.add(_lbtcFeeError(asset));
  }

  Future<void> validateTransaction() async {
    final run = ++_latestRun;
    final asset = ref.read(selectedAssetProvider);
    final amount = ref.read(finalAmountProvider);
    final address = ref.read(cleanAddressProvider);
    final request = ref.read(paymentRequestProvider);
    final networkType = networkTypeOf(request);
    final isDrainTransaction = ref.read(isDrainTransactionProvider);

    _log.debug(
      _tag,
      'Starting transaction validation — asset: ${asset.ticker}, '
      'network: ${networkType.name}, isDrain: $isDrainTransaction, '
      'address entered: ${address.isNotEmpty}',
    );

    final errors = <SendValidationError>[];
    final refusal = switch (request) {
      InvalidPaymentRequest(:final error) => error,
      ValidPaymentRequest() => null,
    };
    final refused = refusal == null ? null : _refusedDestination(refusal);

    // A request refused for what it asks (`bitcoin:?lightning=…`) says so
    // even with no address in it; otherwise no address is a missing input.
    if (address.isEmpty &&
        refused?.code != SendValidationErrorCode.paymentRequestRefused) {
      _log.warning(_tag, 'Validation failed: address is empty');
      errors.add(
        const SendValidationError(
          code: SendValidationErrorCode.addressRequired,
          category: SendValidationErrorCategory.address,
        ),
      );
    } else if (refused != null) {
      _log.warning(
        _tag,
        'Validation failed: destination refused: ${refusal?.name}',
      );
      errors.add(refused);
    }

    if (address.isNotEmpty && networkType != NetworkType.unknown) {
      if (asset != Asset.btc && networkType == NetworkType.bitcoin) {
        _log.warning(
          _tag,
          'Asset/network mismatch: ${asset.ticker} cannot be sent over Bitcoin network',
        );
        errors.add(
          SendValidationError(
            code: SendValidationErrorCode.assetLiquidOnly,
            category: SendValidationErrorCategory.network,
            params: {'asset': asset.name},
          ),
        );
      }

      if (asset == Asset.btc && networkType == NetworkType.liquid) {
        _log.warning(
          _tag,
          'Asset/network mismatch: BTC cannot be sent over the Liquid network',
        );
        errors.add(
          const SendValidationError(
            code: SendValidationErrorCode.liquidOnly,
            category: SendValidationErrorCategory.network,
          ),
        );
      }
    }

    if (amount <= 0) {
      _log.warning(_tag, 'Validation failed: amount must be > 0');
      errors.add(
        const SendValidationError(
          code: SendValidationErrorCode.amountPositive,
          category: SendValidationErrorCategory.amount,
        ),
      );
    }

    await _validateAmountLimits(asset, amount, networkType, address, errors);

    if (errors.isNotEmpty) {
      if (_superseded(run)) return;
      _log.info(
        _tag,
        'Validation completed with ${errors.length} error(s) before balance check: $errors',
      );
      state = SendValidationState(
        isValid: false,
        errors: errors,
        canProceed: false,
      );
      return;
    }

    if (!isDrainTransaction) {
      await _validateBalanceWithFees(asset, amount, errors);
    } else {
      try {
        _log.debug(
          _tag,
          'Drain transaction: checking balance and fee estimation',
        );
        final balanceResult = await ref.read(
          selectedAssetBalanceRawProvider.future,
        );

        final feeEstimation = await ref.read(feeEstimationProvider.future);
        // Max on a token sends the whole token balance: the fee comes from
        // L-BTC, never out of the token.
        final paysFeeInLbtc = _paysFeeInLbtc(asset);
        final lbtcBalance = paysFeeInLbtc ? await _lbtcBalance() : null;

        balanceResult.fold(
          (error) {
            _log.error(
              _tag,
              'Failed to fetch balance for drain transaction: ${error.description}',
            );
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.balanceCheck,
                category: SendValidationErrorCategory.balance,
              ),
            );
          },
          (balance) {
            _log.debug(_tag, 'Balance for drain fetched');
            if (balance <= BigInt.zero) {
              _log.warning(
                _tag,
                'Drain validation failed: balance is zero or negative',
              );
              errors.add(
                const SendValidationError(
                  code: SendValidationErrorCode.insufficientBalance,
                  category: SendValidationErrorCategory.balance,
                ),
              );
            }
          },
        );

        if (paysFeeInLbtc) {
          _checkLbtcForFee(asset, feeEstimation, lbtcBalance, errors);
        }

        if (feeEstimation.hasError) {
          _log.warning(
            _tag,
            'Fee estimation error during drain validation: ${feeEstimation.errorMessage}',
          );
          if (feeEstimation.errorMessage == 'INVALID_ADDRESS') {
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.addressUnrecognized,
                category: SendValidationErrorCategory.address,
              ),
            );
          } else if (feeEstimation.errorMessage == 'SELF_TRANSFER') {
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.selfTransfer,
                category: SendValidationErrorCategory.address,
              ),
            );
          } else if (feeEstimation.errorMessage == 'PENDING_PAYMENTS') {
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.pendingPayments,
                category: SendValidationErrorCategory.balance,
              ),
            );
          } else if (feeEstimation.errorMessage ==
              FeeEstimation.feeUnavailable) {
            // Nothing the user entered is wrong. The fee choice says that
            // the rate is missing, and Review stops there and asks again.
          } else if (feeEstimation.errorMessage ==
              FeeEstimation.insufficientFeeAsset) {
            // Only a token send gets it, and the L-BTC check above reports
            // it.
          } else if (feeEstimation.errorMessage != 'INSUFFICIENT_FUNDS') {
            errors.add(
              SendValidationError(
                code: SendValidationErrorCode.validationFailed,
                category: SendValidationErrorCategory.unknown,
              ),
            );
          }
        } else {
          _log.debug(_tag, 'Drain fee estimated');
        }
      } catch (e, stackTrace) {
        _log.critical(
          _tag,
          'Unexpected error during drain transaction validation',
          error: e,
          stackTrace: stackTrace,
        );
        errors.add(
          const SendValidationError(
            code: SendValidationErrorCode.balanceCheck,
            category: SendValidationErrorCategory.balance,
          ),
        );
      }
    }

    if (_superseded(run)) {
      _log.debug(_tag, 'Validation superseded by a newer edit');
      return;
    }

    if (errors.isEmpty) {
      _log.info(
        _tag,
        'Validation passed — asset: ${asset.ticker}, '
        'network: ${networkType.name}',
      );
    } else {
      _log.info(
        _tag,
        'Validation failed with ${errors.length} error(s): $errors',
      );
    }

    state = SendValidationState(
      isValid: errors.isEmpty,
      errors: errors,
      canProceed: errors.isEmpty && address.isNotEmpty && amount > 0,
    );
  }

  Future<void> _validateBalanceWithFees(
    Asset asset,
    int amount,
    List<SendValidationError> errors,
  ) async {
    if (asset == Asset.btc) {
      try {
        final balanceResult = await ref.read(
          selectedAssetBalanceRawProvider.future,
        );
        balanceResult.fold((_) {}, (balance) {
          if (BigInt.from(amount) > balance) {
            _log.warning(_tag, 'BTC validation: amount exceeds raw balance');
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.amountExceedsBalance,
                category: SendValidationErrorCategory.balance,
              ),
            );
          }
        });
      } catch (e, stackTrace) {
        _log.warning(
          _tag,
          'BTC balance pre-check failed (deferring to SDK): $e',
          error: e,
          stackTrace: stackTrace,
        );
      }
      return;
    }
    try {
      _log.debug(_tag, 'Validating balance with fees — asset: ${asset.ticker}');
      final balanceResult = await ref.read(
        selectedAssetBalanceRawProvider.future,
      );

      final feeEstimation = await ref.read(feeEstimationProvider.future);
      final paysFeeInLbtc = _paysFeeInLbtc(asset);
      final lbtcBalance = paysFeeInLbtc ? await _lbtcBalance() : null;

      balanceResult.fold(
        (error) {
          _log.error(
            _tag,
            'Failed to fetch ${asset.ticker} balance: ${error.description}',
          );
          errors.add(
            const SendValidationError(
              code: SendValidationErrorCode.balanceCheck,
              category: SendValidationErrorCategory.balance,
            ),
          );
        },
        (balance) {
          _log.debug(_tag, '${asset.ticker} balance fetched');
          final exceedsBalance = BigInt.from(amount) > balance;
          if (exceedsBalance) {
            _log.warning(
              _tag,
              'Insufficient ${asset.ticker} balance for the requested amount',
            );
            errors.add(
              const SendValidationError(
                code: SendValidationErrorCode.amountExceedsBalance,
                category: SendValidationErrorCategory.balance,
              ),
            );
          }
          // Each balance has its own check and its own message, so a token
          // short of both says both.
          if (paysFeeInLbtc) {
            _checkLbtcForFee(asset, feeEstimation, lbtcBalance, errors);
          }
          if (exceedsBalance) return;

          if (feeEstimation.isValid) {
            // Only an L-BTC send pays its fee out of the balance it sends.
            if (paysFeeInLbtc) return;
            final totalNeeded = BigInt.from(amount) + feeEstimation.fees;
            _log.debug(_tag, 'Fee estimated');

            if (totalNeeded > balance) {
              final feesInSats = feeEstimation.fees.toInt();
              final satText = feesInSats == 1 ? 'sat' : 'sats';

              _log.warning(
                _tag,
                'Insufficient ${asset.ticker} balance after fees',
              );
              errors.add(
                SendValidationError(
                  code: SendValidationErrorCode.insufficientWithFees,
                  category: SendValidationErrorCategory.balance,
                  params: {
                    'total': totalNeeded.toString(),
                    'amount': amount.toString(),
                    'fee': feesInSats.toString(),
                    'satText': satText,
                    'balance': balance.toString(),
                  },
                ),
              );
            }
          } else if (feeEstimation.hasError) {
            _log.warning(
              _tag,
              'Fee estimation error during balance validation: ${feeEstimation.errorMessage}',
            );
            if (feeEstimation.errorMessage == 'INSUFFICIENT_FUNDS' ||
                feeEstimation.errorMessage ==
                    FeeEstimation.insufficientFeeAsset) {
              // The balance checks above report what they can tell.
            } else if (feeEstimation.errorMessage == 'INVALID_ADDRESS') {
              errors.add(
                const SendValidationError(
                  code: SendValidationErrorCode.addressUnrecognized,
                  category: SendValidationErrorCategory.address,
                ),
              );
            } else if (feeEstimation.errorMessage == 'SELF_TRANSFER') {
              errors.add(
                const SendValidationError(
                  code: SendValidationErrorCode.selfTransfer,
                  category: SendValidationErrorCategory.address,
                ),
              );
            } else if (feeEstimation.errorMessage == 'PENDING_PAYMENTS') {
              errors.add(
                const SendValidationError(
                  code: SendValidationErrorCode.pendingPayments,
                  category: SendValidationErrorCategory.balance,
                ),
              );
            } else {
              errors.add(
                SendValidationError(
                  code: SendValidationErrorCode.feeCalcFailed,
                  category: SendValidationErrorCategory.fee,
                ),
              );
            }
          }
        },
      );
    } catch (e, stackTrace) {
      _log.critical(
        _tag,
        'Unexpected error validating balance with fees',
        error: e,
        stackTrace: stackTrace,
      );
      errors.add(
        SendValidationError(
          code: SendValidationErrorCode.validateBalanceFees,
          category: SendValidationErrorCategory.balance,
        ),
      );
    }
  }

  Future<void> _validateAmountLimits(
    Asset asset,
    int amount,
    NetworkType networkType,
    String address,
    List<SendValidationError> errors,
  ) async {
    if (amount <= 0) {
      return;
    }

    _log.debug(
      _tag,
      'Validating amount limits — asset: ${asset.ticker}, network: ${networkType.name}',
    );

    try {
      if (asset == Asset.btc) {
        _checkBitcoinMinimum(amount, address, errors);
        return;
      }
      if (asset == Asset.lbtc) {
        // L-BTC sends go out over Liquid only; there are no provider-imposed
        // amount limits to fetch. The Lightning min/max lookup that stood here
        // died with the Lightning send path.
        return;
      }

      if (asset == Asset.usdt) {
        const minUsdt = 50000000; // 0.5 USDT
        if (amount < minUsdt) {
          _log.warning(_tag, 'USDT amount is below the 0.5 USDT minimum');
          errors.add(
            const SendValidationError(
              code: SendValidationErrorCode.minUsdt,
              category: SendValidationErrorCategory.limits,
            ),
          );
        }
        return;
      }

      if (asset == Asset.depix) {
        const minDepix = 100000000; // 1 Depix
        if (amount < minDepix) {
          _log.warning(_tag, 'Depix amount is below the 1.0 Depix minimum');
          errors.add(
            const SendValidationError(
              code: SendValidationErrorCode.minDepix,
              category: SendValidationErrorCategory.limits,
            ),
          );
        }
        return;
      }
    } catch (e, stackTrace) {
      _log.error(
        _tag,
        'Error validating amount limits for ${asset.ticker}',
        error: e,
        stackTrace: stackTrace,
      );
      errors.add(
        SendValidationError(
          code: SendValidationErrorCode.validateLimits,
          category: SendValidationErrorCategory.limits,
        ),
      );
    }
  }

  /// Adds the error of a Bitcoin send below the dust limit of [address],
  /// with that limit, so the form names the minimum before any build.
  ///
  /// When the rule of the core cannot be read, the check is left out
  /// rather than failed: the core still refuses a dust output when it
  /// builds the send, and a missing hint must not block a valid amount.
  void _checkBitcoinMinimum(
    int amount,
    String address,
    List<SendValidationError> errors,
  ) {
    final BigInt? minimum;
    try {
      minimum = CoreSyncHelpers.instance.bitcoinMinSendSat(address);
    } catch (e, stackTrace) {
      _log.warning(
        _tag,
        'Bitcoin minimum unavailable; the build checks it',
        error: e,
        stackTrace: stackTrace,
      );
      return;
    }
    if (minimum == null || BigInt.from(amount) >= minimum) return;
    _log.warning(_tag, 'BTC amount is below the minimum of its address');
    errors.add(
      SendValidationError(
        code: SendValidationErrorCode.belowDustLimit,
        category: SendValidationErrorCategory.limits,
        params: {'minimum': minimum},
      ),
    );
  }

  void clearValidation() {
    _log.debug(_tag, 'Clearing validation state');
    // A check still running belongs to the form that was cleared.
    _latestRun++;
    state = const SendValidationState();
  }
}

class SendValidationState {
  final bool isValid;
  final List<SendValidationError> errors;
  final bool canProceed;

  const SendValidationState({
    this.isValid = false,
    this.errors = const [],
    this.canProceed = false,
  });

  /// The errors that the form shows: the errors about what the user
  /// entered. An empty field is not an error on screen.
  List<SendValidationError> get shownErrors => [
    for (final error in errors)
      if (!error.code.isMissingInput) error,
  ];

  /// True when the form has an error that a fee estimate cannot change: no
  /// estimate is built. A balance error still lets it run, because the fee
  /// is part of what the balance has to cover.
  bool get blocksFeeEstimate => errors.any(
    (error) => error.category != SendValidationErrorCategory.balance,
  );
}

final sendValidationControllerProvider =
    StateNotifierProvider<SendValidationController, SendValidationState>((ref) {
      return SendValidationController(ref);
    });
