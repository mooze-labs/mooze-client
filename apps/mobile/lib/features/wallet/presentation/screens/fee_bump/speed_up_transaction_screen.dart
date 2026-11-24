import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/domain/entities/fee_bump.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/fee_bump_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/outgoing_operations_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/send_outcome_unknown_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/custom_fee_rate_option.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/send_flow_parts.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/sats_input_formatter.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/widgets.dart';

/// Speeds up an unconfirmed Bitcoin send: the same payment again, at a
/// higher fee rate, paid from its change (BIP125 replace-by-fee).
///
/// The rate comes from the fee speeds of the send flow, or a rate set by
/// hand. Review builds the bump in the core and shows its exact fee; the
/// slide confirms that draft and no other. A broadcast whose outcome is
/// unknown opens the outcome screen, which never sends it again.
class SpeedUpTransactionScreen extends ConsumerStatefulWidget {
  const SpeedUpTransactionScreen({super.key, required this.quote});

  /// What the bump starts from.
  final FeeBumpQuote quote;

  static Future<void> show(BuildContext context, FeeBumpQuote quote) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SpeedUpTransactionScreen(quote: quote),
      ),
    );
  }

  @override
  ConsumerState<SpeedUpTransactionScreen> createState() =>
      _SpeedUpTransactionScreenState();
}

class _SpeedUpTransactionScreenState
    extends ConsumerState<SpeedUpTransactionScreen> {
  static const _tag = 'SpeedUp';
  final _log = AppLoggerService();

  /// A speed-up is about time: the fast rate comes first.
  FeeSpeed _speed = FeeSpeed.fast;

  /// A rate set by hand, which replaces the speed.
  double? _customRate;

  /// The bump built for review, once the user reviewed a rate.
  FeeBumpDraft? _draft;

  bool _preparing = false;
  bool _confirming = false;
  bool _sent = false;

  /// Why the last review or confirm did not go through.
  String? _error;

  FeeBumpQuote get _quote => widget.quote;

  /// The rate of the choice on screen, or null while there is none.
  double? _rate(BitcoinFeeEstimate? estimate) {
    final custom = _customRate;
    if (custom != null) return custom;
    if (estimate == null) return null;
    return switch (_speed) {
      FeeSpeed.low => estimate.lowFeeSatPerVByte,
      FeeSpeed.medium => estimate.mediumFeeSatPerVByte,
      FeeSpeed.fast => estimate.fastFeeSatPerVByte,
    }.toDouble();
  }

  /// Why [rate] cannot replace the transaction, or null when it can.
  String? _rateProblem(AppLocalizations t, double rate) {
    if (rate < _quote.minFeeRateSatPerVByte) {
      return t.speed_up_rate_too_low(_format(_quote.minFeeRateSatPerVByte));
    }
    final max = _quote.maxFeeRateSatPerVByte;
    if (max != null && rate > max) {
      return t.speed_up_change_too_small(_format(max));
    }
    return null;
  }

  String _format(double rate) => formatFeeRate(context, rate);

  String _sats(int sats) => '${SatsInputFormatter.formatValue(sats)} sats';

  /// What a refused review or confirm means for the user.
  String _failureText(AppLocalizations t, ServiceFailure failure) {
    return switch (failure.kind) {
      ServiceFailureKind.draftStale ||
      ServiceFailureKind.feeLimitExceeded ||
      ServiceFailureKind.amountChanged => t.speed_up_review_again,
      ServiceFailureKind.feeBumpRefused => switch (failure.feeBumpRefusal) {
        FeeBumpRefusal.noChange => t.speed_up_no_change,
        FeeBumpRefusal.changeTooSmall => t.speed_up_change_too_small(
          _format(_quote.maxFeeRateSatPerVByte ?? 0),
        ),
        FeeBumpRefusal.rateTooLow => t.speed_up_rate_too_low(
          _format(_quote.minFeeRateSatPerVByte),
        ),
        FeeBumpRefusal.operationPending => t.speed_up_pending_operation,
        FeeBumpRefusal.hasDescendants => t.speed_up_has_descendants,
        _ => t.speed_up_unavailable,
      },
      _ => _otherFailureText(t, failure),
    };
  }

  /// A failure with no copy of its own: the generic text on screen, the
  /// core's text in the log.
  String _otherFailureText(AppLocalizations t, ServiceFailure failure) {
    _log.warning(_tag, 'Fee bump failed: ${failure.message}');
    return t.speed_up_failed;
  }

  Future<void> _review(double rate) async {
    if (_preparing) return;
    final t = AppLocalizations.of(context);
    setState(() {
      _preparing = true;
      _error = null;
    });
    final service = ref.read(bitcoinWalletServiceProvider);
    final result = await service.prepareFeeBump(_quote.txid, rate);
    if (!mounted) return;
    setState(() {
      _preparing = false;
      result.match(
        (failure) => _error = _failureText(t, failure),
        (draft) => _draft = draft,
      );
    });
  }

  Future<void> _confirm() async {
    final draft = _draft;
    if (draft == null || _confirming) return;
    final t = AppLocalizations.of(context);
    setState(() {
      _confirming = true;
      _error = null;
    });
    final service = ref.read(bitcoinWalletServiceProvider);
    final result = await service.confirmFeeBump(draft.draftId);
    // The journal keeps the outcome when the screen is gone: the pending
    // banner shows an unknown one.
    unawaited(_reloadOperations());
    if (!mounted) return;
    await result.match(
      (failure) async {
        // It may have reached the network: never review or send it again
        // from here, only check it.
        if (failure.kind == ServiceFailureKind.submissionUnknown) {
          setState(() => _confirming = false);
          await SendOutcomeUnknownScreen.show(
            context,
            wallet: ChainId.bitcoin,
            asset: Asset.btc,
            amount: BigInt.from(draft.amountSat),
            destination: draft.destination,
          );
          return;
        }
        setState(() {
          _confirming = false;
          _draft = null;
          _error = _failureText(t, failure);
        });
      },
      (_) async {
        ref.invalidate(feeBumpQuoteProvider(_quote.txid));
        unawaited(_refreshWallet());
        setState(() {
          _confirming = false;
          _sent = true;
        });
      },
    );
  }

  Future<void> _reloadOperations() async {
    try {
      await ref.read(outgoingOperationsProvider.notifier).reload();
    } catch (e, st) {
      // The next poll reads the journal again.
      _log.caught(_tag, 'journal not reloaded', e, stackTrace: st);
    }
  }

  Future<void> _refreshWallet() async {
    try {
      final refresh = await ref.read(refreshWalletProvider.future);
      await refresh(strategy: SyncStrategy.light);
    } catch (e, st) {
      // The periodic sync runs anyway.
      _log.caught(_tag, 'wallet refresh failed', e, stackTrace: st);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    if (_sent) {
      return SendStatusScaffold(
        status: PixStatusView(
          kind: PixStatusKind.success,
          title: t.speed_up_sent_title,
          message: t.speed_up_sent_body,
        ),
        bottomAction: PrimaryButton(
          text: t.send_unknown_home,
          onPressed: () => context.go('/home'),
        ),
      );
    }

    // A bump is a send again: a send or a bump of this wallet with an
    // unknown outcome blocks it. A peg-in of unknown outcome does not.
    final blocked =
        ref.watch(
          blockingOperationProvider((ChainId.bitcoin, SpendKind.send)),
        ) !=
        null;
    final estimate = ref.watch(bitcoinFeeEstimateProvider);
    final rate = _rate(estimate.valueOrNull);
    final problem = rate == null ? null : _rateProblem(t, rate);
    final draft = _draft;
    final canReview =
        _quote.canBump &&
        !blocked &&
        rate != null &&
        problem == null &&
        !_preparing;

    return PopScope(
      canPop: !_confirming,
      child: SendFlowScaffold(
        title: t.speed_up_title,
        canLeave: !_confirming,
        bottomAction: draft == null
            ? PrimaryButton(
                text: t.speed_up_review,
                isEnabled: canReview,
                isLoading: _preparing,
                onPressed: canReview ? () => _review(rate) : null,
              )
            : SlideToConfirmButton(
                text: _confirming
                    ? t.common_sending
                    : t.wallet_slide_to_confirm,
                isLoading: _confirming,
                isEnabled: !blocked,
                onSlideComplete: _confirming || blocked ? () {} : _confirm,
              ),
        children: [
          SendNotice(
            icon: PixIcons.info,
            tone: PixTone.brand,
            message: t.speed_up_intro,
          ),
          const SizedBox(height: 24),
          SendSummaryPanel(
            rows: [
              SendSummaryRow(
                label: t.speed_up_recipient_gets,
                value: _sats(_quote.amountSat),
              ),
              SendSummaryRow(
                label: t.speed_up_current_fee,
                value: _sats(_quote.feeSat),
                detail: SendQuietText(
                  '${_format(_quote.feeRateSatPerVByte)} sat/vB',
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          if (!_quote.canBump)
            SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.warning,
              message: _quote.changeSat == 0
                  ? t.speed_up_no_change
                  : t.speed_up_change_too_small(
                      _format(_quote.maxFeeRateSatPerVByte ?? 0),
                    ),
            )
          else if (blocked)
            SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.warning,
              message: t.speed_up_pending_operation,
            )
          else if (draft == null)
            ..._rateChoice(t, estimate, rate, problem)
          else
            ..._reviewed(t, draft),
          if (_error case final message?) ...[
            const SizedBox(height: 16),
            SendNotice(
              icon: PixIcons.error,
              tone: PixTone.negative,
              message: message,
            ),
          ],
        ],
      ),
    );
  }

  /// The speeds, a rate set by hand, and why a rate cannot replace the
  /// transaction.
  List<Widget> _rateChoice(
    AppLocalizations t,
    AsyncValue<BitcoinFeeEstimate?> estimate,
    double? rate,
    String? problem,
  ) {
    final rates = estimate.valueOrNull;
    final min = _quote.minFeeRateSatPerVByte;
    return [
      if (rates != null || estimate.isLoading) ...[
        FeeSpeedSelector(
          // A rate set by hand leaves no speed selected.
          selectedSpeed: _customRate == null ? _speed : null,
          lowFeeLoading: true,
          onSpeedChanged: (speed) => setState(() {
            _speed = speed;
            _customRate = null;
            _error = null;
          }),
          lowFeeSatPerVByte: rates?.lowFeeSatPerVByte,
          mediumFeeSatPerVByte: rates?.mediumFeeSatPerVByte,
          fastFeeSatPerVByte: rates?.fastFeeSatPerVByte,
        ),
        if (rates != null)
          CustomFeeRateOption(
            rate: _customRate,
            estimate: rates,
            onChanged: (rate) => setState(() {
              _customRate = rate;
              _error = null;
            }),
          ),
      ] else
        // No fee source answered: the rate is set by hand.
        ManualFeeRateOption(
          rate: _customRate,
          onChanged: (rate) => setState(() {
            _customRate = rate;
            _error = null;
          }),
        ),
      const SizedBox(height: 12),
      SendQuietText(t.speed_up_min_rate(_format(min))),
      if (problem != null) ...[
        const SizedBox(height: 12),
        SendNotice(
          icon: PixIcons.warning,
          tone: PixTone.warning,
          message: problem,
          body: rate != null && rate < min
              ? Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => setState(() {
                      _customRate = min;
                      _error = null;
                    }),
                    child: Text(t.speed_up_use_rate(_format(min))),
                  ),
                )
              : null,
        ),
      ],
    ];
  }

  /// The bump as the core built it: the fee it pays, what it adds, and
  /// the payment it keeps.
  List<Widget> _reviewed(AppLocalizations t, FeeBumpDraft draft) {
    return [
      SendSummaryPanel(
        rows: [
          SendSummaryRow(
            label: t.speed_up_new_fee,
            value: _sats(draft.feeSat),
            detail: SendQuietText(
              '${_format(draft.feeRateSatPerVByte)} sat/vB',
              textAlign: TextAlign.end,
            ),
          ),
          SendSummaryRow(
            label: t.speed_up_extra_fee,
            value: '+${_sats(draft.extraFeeSat)}',
            highlight: true,
          ),
          SendSummaryRow(
            label: t.speed_up_recipient_gets,
            value: _sats(draft.amountSat),
          ),
        ],
      ),
      const SizedBox(height: 14),
      SendQuietText(t.speed_up_extra_from_change),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          onPressed: _confirming ? null : () => setState(() => _draft = null),
          child: Text(t.speed_up_change_rate),
        ),
      ),
    ];
  }
}
