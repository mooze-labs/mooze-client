import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
// Phase 2.3.3: hide V2's `balanceProvider` to avoid colliding with the
// legacy `balanceProvider(Asset asset)` family this screen uses
// throughout. Phase 2.7 cleanup migrates the screen to V2's per-asset
// provider and removes the hide directive.
import 'package:mooze_mobile/app/di/v2_providers.dart' hide balanceProvider;
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_status_view.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/outgoing_operation.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/sats_input_formatter.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/prices/providers/conversion_quote_provider.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';
import 'package:mooze_mobile/shared/prices/store/locale_string_provider.dart';
import 'package:mooze_mobile/shared/prices/store/price_quotes_notifier.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../providers/send_funds/fee_speed_provider.dart';
import '../../providers/send_funds/network_detection_provider.dart';
import '../../providers/send_funds/partially_signed_transaction_provider.dart';
import '../../providers/send_funds/send_validation_controller.dart';
import '../../providers/send_funds/transaction_loading_provider.dart';
import '../../providers/outgoing_operations_provider.dart';
import '../../providers/send_execution_provider.dart';
import '../../widgets/send_funds/payjoin_fee_text.dart';
import '../../widgets/send_funds/send_flow_parts.dart';
import '../../widgets/send_funds/send_quote_line.dart';
import 'send_outcome_unknown_screen.dart';
import 'transaction_sent_screen.dart';

/// Review step of a Liquid send.
///
/// The amount is the hero. Below it come the destination with its network
/// badge and one glass panel with the fee. The slide-to-confirm control
/// stays pinned at the bottom.
class ReviewTransactionScreen extends ConsumerStatefulWidget {
  const ReviewTransactionScreen({super.key});

  @override
  ConsumerState<ReviewTransactionScreen> createState() =>
      _ReviewTransactionScreenState();
}

class _ReviewTransactionScreenState
    extends ConsumerState<ReviewTransactionScreen> {
  bool _isConfirming = false;

  /// The form changed under this review: the transaction is built again
  /// from inputs the user did not review.
  bool _formChanged = false;
  final _log = AppLoggerService();
  static const _tag = 'ReviewTransaction';

  @override
  Widget build(BuildContext context) {
    // What is on screen loads again only when the form changed under the
    // review (a payment link applied over it, a reset). The review then
    // goes back to the form, so it never turns into another transaction in
    // front of the user. A first load or an error never closes it: an
    // error stays until the user goes back.
    ref.listen(psbtProvider, (previous, next) {
      if (previous == null || previous.isLoading || !next.isLoading) return;
      _formChanged = true;
    });
    // Rebuilt when the route comes back on top: a review covered when the
    // form changed leaves then.
    if (_formChanged && (ModalRoute.isCurrentOf(context) ?? false)) {
      _leaveForChangedForm();
    }

    final psbtAsyncValue = ref.watch(psbtProvider);
    final bitcoinPrice = ref.watch(displayPriceProvider(Asset.btc));
    final currencySymbol = ref.watch(currencySymbolProvider);
    final validationState = ref.watch(sendValidationControllerProvider);

    return psbtAsyncValue.when(
      data: (psbtEither) => psbtEither.fold(
        (error) {
          _log.error(_tag, 'PSBT preparation returned an error: $error');
          return _buildErrorScreen(context, error.localize(context));
        },
        (psbt) {
          _log.debug(
            _tag,
            'PSBT ready for review — asset: ${psbt.asset.ticker}, '
            'network: ${psbt.blockchain.name}',
          );
          return _buildSuccessScreen(
            context,
            psbt,
            bitcoinPrice,
            currencySymbol,
            validationState,
            psbt.drain,
          );
        },
      ),
      loading: () {
        _log.debug(_tag, 'Waiting for PSBT to be prepared...');
        return _buildLoadingScreen(context);
      },
      error: (error, stackTrace) {
        _log.critical(
          _tag,
          'PSBT provider threw an unhandled exception',
          error: error,
          stackTrace: stackTrace,
        );
        final t = AppLocalizations.of(context);
        return _buildErrorScreen(
          context,
          error is BitcoinFeeUnavailable
              ? t.wallet_send_review_fee_unavailable
              : t.wallet_send_review_prepare_error,
        );
      },
    );
  }

  /// Closes this review, and only it, when it is on top. A route opened
  /// over it (an outcome screen, a dialog, a form opened by a payment link)
  /// is never closed, and a review already leaving never closes the form
  /// below it.
  void _leaveForChangedForm() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Asked again: a route may have opened over the review since it built.
      if (ModalRoute.isCurrentOf(context) != true) return;
      if (!Navigator.of(context).canPop()) return;
      Navigator.of(context).pop();
    });
  }

  Widget _buildLoadingScreen(BuildContext context) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.processing,
        title: t.wallet_send_preparing,
      ),
    );
  }

  /// [message] is already in the user's language.
  Widget _buildErrorScreen(BuildContext context, String message) {
    final t = AppLocalizations.of(context);
    return SendStatusScaffold(
      status: PixStatusView(
        kind: PixStatusKind.failure,
        title: t.wallet_send_prepare_error,
        message: message,
      ),
      bottomAction: PrimaryButton(
        text: t.common_back,
        onPressed: () => context.pop(),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────
  // Success state — the review screen the user actually sees.
  // ─────────────────────────────────────────────────────────────────

  Widget _buildSuccessScreen(
    BuildContext context,
    PartiallySignedTransaction psbt,
    AsyncValue<double> bitcoinPrice,
    String currencySymbol,
    SendValidationState validationState,
    bool isDrainTransaction,
  ) {
    final t = AppLocalizations.of(context);

    final blocked =
        ref.watch(
          blockingOperationProvider((
            psbt.blockchain == Blockchain.bitcoin
                ? ChainId.bitcoin
                : ChainId.liquid,
            SpendKind.send,
          )),
        ) !=
        null;

    final NetworkType networkType = switch (psbt.blockchain) {
      Blockchain.bitcoin => NetworkType.bitcoin,
      Blockchain.lightning => NetworkType.unknown,
      Blockchain.liquid => NetworkType.liquid,
    };

    // No leaving while the broadcast runs: the system back, the swipe and
    // the app bar back all stay on this screen until the outcome is known.
    return PopScope(
      canPop: !_isConfirming,
      child: SendFlowScaffold(
        canLeave: !_isConfirming,
        title: isDrainTransaction
            ? t.wallet_send_all_title
            : t.wallet_send_title,
        bottomAction: SlideToConfirmButton(
          text: t.common_confirm,
          isLoading: _isConfirming,
          // A send of this wallet with an unknown outcome could be spent a
          // second time: the slide stays off until the core settles it.
          isEnabled: !blocked,
          onSlideComplete: () {
            if (!blocked) _confirmTransaction(context, ref, psbt);
          },
        ),
        children: [
          if (isDrainTransaction) ...[
            SendNotice(
              icon: PixIcons.info,
              tone: PixTone.warning,
              message: t.wallet_send_all_info,
            ),
            const SizedBox(height: 24),
          ],
          _HeroAmount(
            psbt: psbt,
            isDrain: isDrainTransaction,
            currencySymbol: currencySymbol,
          ),
          const SizedBox(height: 28),
          SendRecipient(
            label: t.wallet_send_destination_address,
            address: psbt.destination,
            network: networkType,
          ),
          const SizedBox(height: 24),
          SendSummaryPanel(
            rows: [
              switch (psbt) {
                // A PayJoin: SideSwap's L-BTC pays the network fee, for its
                // fee in the token sent.
                PreparedStablecoinTransaction(:final assetFee?) =>
                  SendSummaryRow(
                    label: t.wallet_send_network_fee,
                    value: payjoinFeeText(t, psbt.asset, assetFee),
                    detail: SendQuietText(
                      t.wallet_send_fee_payjoin_note(psbt.asset.ticker),
                      textAlign: TextAlign.end,
                    ),
                  ),
                _ => SendSummaryRow(
                  label: t.wallet_send_network_fee,
                  value: _formatNetworkFee(
                    context,
                    psbt.networkFees,
                    psbt.asset,
                  ),
                  detail: _FeeFiatLine(
                    networkFees: psbt.networkFees,
                    bitcoinPrice: bitcoinPrice,
                    currencySymbol: currencySymbol,
                  ),
                ),
              },
            ],
          ),
          if (validationState.errors.isNotEmpty) ...[
            const SizedBox(height: 16),
            SendNotice(
              icon: PixIcons.warning,
              tone: PixTone.negative,
              message: t.wallet_send_dust_warning,
            ),
          ],
        ],
      ),
    );
  }

  static String _formatNetworkFee(
    BuildContext context,
    BigInt fees,
    Asset asset,
  ) {
    final t = AppLocalizations.of(context);
    if (fees == BigInt.zero) return t.wallet_send_free;
    if (asset == Asset.btc || asset == Asset.lbtc) {
      final satText = fees == BigInt.one ? 'sat' : 'sats';
      return '${SatsInputFormatter.formatValue(fees.toInt())} $satText';
    }
    final lbtcAmount = fees;
    return '$lbtcAmount Sats (L-BTC)';
  }

  void _confirmTransaction(
    BuildContext context,
    WidgetRef ref,
    PartiallySignedTransaction psbt,
  ) async {
    if (_isConfirming) {
      _log.debug(_tag, 'Confirm transaction ignored: already confirming');
      return;
    }

    _log.info(
      _tag,
      'User confirmed transaction — asset: ${psbt.asset.ticker}, '
      'network: ${psbt.blockchain.name}',
    );

    setState(() => _isConfirming = true);
    final analytics = ref.read(analyticsProvider);
    final analyticsChain = psbt.blockchain == Blockchain.bitcoin
        ? 'bitcoin'
        : 'liquid';
    analytics.track(AnalyticsEvent.send('send_started', analyticsChain));
    var outcomeReported = false;

    try {
      // The broadcast runs in a provider: its outcome survives this screen.
      final execution = ref.read(sendExecutionProvider.notifier);
      final result = await execution.run(psbt);
      // Gone meanwhile: the root listener shows the outcome.
      if (!mounted) return;
      execution.markHandled();

      outcomeReported = true;
      result.fold(
        (error) {
          final unknown = error.type == WalletErrorType.submissionUnknown;
          analytics.track(
            AnalyticsEvent.send(
              'send_failed',
              analyticsChain,
              errorCode: unknown ? 'submission_unknown' : 'unknown',
            ),
          );
          _log.error(_tag, 'Transaction broadcast failed: $error');
          if (!context.mounted) return;
          // The broadcast may have reached the network: never "try
          // again", only check or rebroadcast the same transaction.
          if (unknown) {
            SendOutcomeUnknownScreen.show(
              context,
              wallet: psbt.blockchain == Blockchain.bitcoin
                  ? ChainId.bitcoin
                  : ChainId.liquid,
              asset: psbt.asset,
              amount: psbt.satoshi,
              destination: psbt.destination,
            );
            return;
          }
          // Nothing was signed: the reviewed transaction can no longer go
          // out as it is. The user reviews the send again.
          if (error.needsNewReview) {
            ref
                .read(transactionPreparationControllerProvider.notifier)
                .setError(error.localizeType(context));
            context.pop();
            return;
          }
          _showErrorDialog(context, error.localize(context));
        },
        (transaction) {
          analytics.track(
            AnalyticsEvent.send('send_submission_succeeded', analyticsChain),
          );
          _log.info(
            _tag,
            'Transaction broadcast successful — asset: ${psbt.asset.ticker}, '
            'network: ${psbt.blockchain.name}',
          );
          // Phase 2.3.3: routes through V2 `RefreshWalletUseCase(light)`.
          // Fire-and-forget — failure to refresh is not a send failure
          // (the broadcast already succeeded); orchestrator's tx
          // stream + periodic ticker reconcile UI state on the next
          // emission.
          Future<void>.microtask(() async {
            try {
              final useCase = await ref.read(refreshWalletProvider.future);
              await useCase(strategy: SyncStrategy.light);
            } catch (e, st) {
              // The broadcast succeeded: see above.
              _log.caught(_tag, 'refresh after send failed', e, stackTrace: st);
            }
          });
          _showSuccessScreen(context, psbt, transaction.id);
        },
      );
    } catch (e, stackTrace) {
      if (!outcomeReported) {
        analytics.track(
          AnalyticsEvent.send(
            'send_failed',
            analyticsChain,
            errorCode: 'unknown',
          ),
        );
      }
      _log.critical(
        _tag,
        'Unexpected error during transaction confirmation',
        error: e,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        // The detail is in the log above, never on the screen.
        _showErrorDialog(
          context,
          AppLocalizations.of(context).error_something_went_wrong,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isConfirming = false);
      }
    }
  }

  /// [message] is already in the user's language.
  void _showErrorDialog(BuildContext context, String message) {
    showDialog(
      context: context,
      builder: (context) {
        final t = AppLocalizations.of(context);
        final negative = context.colors.negativeColor;

        return GlassAlertDialog(
          title: Column(
            children: [
              const PixIconWell(
                icon: PixIcons.error,
                tone: PixTone.negative,
                size: 56,
              ),
              const SizedBox(height: 16),
              Text(
                t.wallet_send_tx_error_title,
                textAlign: TextAlign.center,
                style: context.textTheme.titleLarge?.copyWith(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.wallet_send_tx_error_desc,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: context.colors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: negative.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: negative.withValues(alpha: 0.30)),
                  ),
                  child: Text(
                    message,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.textPrimary,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  t.wallet_send_tx_error_check,
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: context.colors.textPrimary,
                minimumSize: const Size(64, 48),
              ),
              child: Text(t.common_ok),
            ),
          ],
        );
      },
    );
  }

  void _showSuccessScreen(
    BuildContext context,
    PartiallySignedTransaction psbt,
    String? transactionId,
  ) {
    TransactionSentScreen.show(
      context,
      asset: psbt.asset,
      amount: psbt.satoshi,
      destinationAddress: psbt.destination,
      transactionId: transactionId,
    );
  }
}

/// The hero of the review: the asset, the amount, and its fiat value.
class _HeroAmount extends StatelessWidget {
  final PartiallySignedTransaction psbt;
  final bool isDrain;
  final String currencySymbol;

  const _HeroAmount({
    required this.psbt,
    required this.isDrain,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SendAssetLogo(asset: psbt.asset, size: 32),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                psbt.asset.name,
                style: context.textTheme.titleSmall?.copyWith(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // A drain shows what it sends, from the built transaction, never a
        // balance read live.
        _HeroAmountStack(
          asset: psbt.asset,
          amountInSats: psbt.satoshi,
          currencySymbol: currencySymbol,
        ),
      ],
    );
  }
}

class _HeroAmountStack extends StatelessWidget {
  final Asset asset;
  final BigInt amountInSats;
  final String currencySymbol;

  const _HeroAmountStack({
    required this.asset,
    required this.amountInSats,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context) {
    final isBtcLike = asset == Asset.btc || asset == Asset.lbtc;
    final amount = amountInSats.toDouble() / 100000000;

    final mainStr = isBtcLike
        ? amount.toStringAsFixed(8)
        : amount
              .toStringAsFixed(8)
              .replaceAll(RegExp(r'0+$'), '')
              .replaceAll(RegExp(r'\.$'), '');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // BTC-like assets lead with sats, then show the BTC amount below.
        if (isBtcLike)
          SendHeroAmount(
            digits: SatsInputFormatter.formatValue(amountInSats.toInt()),
            unit: 'sats',
          )
        else
          SendHeroAmount(digits: mainStr, unit: asset.ticker),
        if (isBtcLike) SendQuietText('$mainStr ${asset.ticker}'),
        _HeroFiatLine(
          asset: asset,
          amountInSats: amountInSats,
          currencySymbol: currencySymbol,
        ),
        SendQuoteLine(asset: asset),
      ],
    );
  }
}

class _HeroFiatLine extends ConsumerWidget {
  final Asset asset;
  final BigInt amountInSats;
  final String currencySymbol;

  const _HeroFiatLine({
    required this.asset,
    required this.amountInSats,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formatter = NumberFormat('#,##0.00', ref.watch(localeStringProvider));

    final price = ref.watch(
      priceQuotesProvider.select((quotes) => quotes.priceFor(asset)),
    );
    if (price == null || price <= 0) return const SizedBox.shrink();

    final fiat = asset.toUsd(amountInSats, price);
    return SendQuietText('$currencySymbol ${formatter.format(fiat)}');
  }
}

class _FeeFiatLine extends ConsumerWidget {
  final BigInt networkFees;
  final AsyncValue<double> bitcoinPrice;
  final String currencySymbol;

  const _FeeFiatLine({
    required this.networkFees,
    required this.bitcoinPrice,
    required this.currencySymbol,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Fee fiat is only meaningful for BTC-flavoured fees. L-BTC token
    // fees on Liquid (paid in L-BTC for non-BTC assets) can also be
    // converted via the BTC price, so route both through the same
    // computation.
    if (networkFees == BigInt.zero) return const SizedBox.shrink();
    final formatter = NumberFormat('#,##0.00', ref.watch(localeStringProvider));
    return bitcoinPrice.when(
      data: (price) {
        if (price <= 0) return const SizedBox.shrink();
        final fiat = (networkFees.toDouble() / 100000000) * price;
        return SendQuietText(
          '≈ $currencySymbol ${formatter.format(fiat)}',
          textAlign: TextAlign.end,
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
    );
  }
}
