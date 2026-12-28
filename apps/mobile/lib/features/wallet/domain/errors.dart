import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/domain/entities/payjoin_refusal.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

enum WalletErrorType {
  insufficientFunds,

  /// A Liquid send whose L-BTC balance does not pay the network fee. The
  /// amount itself may be covered: a token send pays its fee in L-BTC.
  insufficientFeeAsset,
  invalidAddress,
  networkError,
  transactionFailed,
  invalidAmount,
  invalidAsset,
  connectionError,
  sdkError,

  /// The broadcast may or may not have reached the network. The user must
  /// not send again; only a check or a rebroadcast of the same transaction.
  submissionUnknown,

  /// The fee rose above the reviewed one; nothing was signed.
  feeLimitExceeded,

  /// The recipient amount differs from the reviewed one; nothing was
  /// signed.
  amountChanged,

  /// The reviewed send can no longer be signed as reviewed: it expired,
  /// the wallet changed, or a coin it spends is spent or reserved. Nothing
  /// was signed.
  draftStale,
}

class WalletError {
  const WalletError(this.type, [this.customDescription]);

  /// The typed outcome of [failure], or [general] for a plain failure. A
  /// submission whose outcome is unknown never becomes a plain failure.
  factory WalletError.fromService(
    ServiceFailure failure,
    WalletError Function(String message) general,
  ) => switch (failure.kind) {
    ServiceFailureKind.submissionUnknown => WalletError(
      WalletErrorType.submissionUnknown,
      failure.message,
    ),
    ServiceFailureKind.feeLimitExceeded => WalletError(
      WalletErrorType.feeLimitExceeded,
      failure.message,
    ),
    ServiceFailureKind.amountChanged => WalletError(
      WalletErrorType.amountChanged,
      failure.message,
    ),
    ServiceFailureKind.draftStale => WalletError(
      WalletErrorType.draftStale,
      failure.message,
    ),
    ServiceFailureKind.payjoinRejected => WalletError(
      switch (failure.payjoinRefusal) {
        PayjoinRefusal.insufficientAsset => WalletErrorType.insufficientFunds,
        // The PayJoin cannot pay the fee: the send still needs L-BTC.
        PayjoinRefusal.assetNotOffered ||
        PayjoinRefusal.feeAboveCap => WalletErrorType.insufficientFeeAsset,
        PayjoinRefusal.orderExpired => WalletErrorType.draftStale,
        PayjoinRefusal.other || null => WalletErrorType.transactionFailed,
      },
      failure.message,
    ),
    ServiceFailureKind.general ||
    ServiceFailureKind.feeBumpRefused => general(failure.message),
  };

  /// Nothing was signed because the send differs from its review: the
  /// user reviews it again, with what the wallet can send now.
  bool get needsNewReview => switch (type) {
    WalletErrorType.feeLimitExceeded ||
    WalletErrorType.amountChanged ||
    WalletErrorType.draftStale => true,
    _ => false,
  };

  /// A send that the core did not build for review: with no draft to
  /// sign, nothing is signed.
  static const noDraft = WalletError(
    WalletErrorType.draftStale,
    'no reviewed draft',
  );

  final WalletErrorType type;
  final String? customDescription;

  /// Text for the logs, with the technical detail. Never shown: the UI calls
  /// [localize].
  String get description {
    if (customDescription != null) {
      return '${_getDefaultDescription(type)}: $customDescription';
    }
    return _getDefaultDescription(type);
  }

  /// The user-facing message of [type], in the app language.
  ///
  /// [customDescription] is the core's or the SDK's text: it stays in the
  /// logs ([description]) and never reaches the screen.
  String localize(BuildContext context) => _localizedDescription(context, type);

  /// Same as [localize].
  String localizeType(BuildContext context) => localize(context);

  @override
  String toString() {
    return 'WalletError(type: $type, description: $description, customDescription: $customDescription)';
  }

  String _getDefaultDescription(WalletErrorType type) {
    switch (type) {
      case WalletErrorType.insufficientFunds:
        return 'Fundos insuficientes na carteira.';
      case WalletErrorType.insufficientFeeAsset:
        return 'L-BTC insuficiente para a taxa da rede.';
      case WalletErrorType.invalidAddress:
        return 'Endereço inválido.';
      case WalletErrorType.networkError:
        return 'Conexão falhou.';
      case WalletErrorType.transactionFailed:
        return 'Transação não pode ser finalizada.';
      case WalletErrorType.invalidAsset:
        return 'Ativo invalido.';
      case WalletErrorType.invalidAmount:
        return 'Valor inválido.';
      case WalletErrorType.connectionError:
        return 'Erro de conexão';
      case WalletErrorType.sdkError:
        return 'Falha interna';
      case WalletErrorType.submissionUnknown:
        return 'Não foi possível confirmar se a transação foi enviada.';
      case WalletErrorType.feeLimitExceeded:
        return 'A taxa mudou desde a revisão.';
      case WalletErrorType.amountChanged:
        return 'O valor mudou desde a revisão.';
      case WalletErrorType.draftStale:
        return 'O envio revisado não vale mais.';
    }
  }

  String _localizedDescription(BuildContext context, WalletErrorType type) {
    final t = AppLocalizations.of(context);
    switch (type) {
      case WalletErrorType.insufficientFunds:
        return t.wallet_errors_insufficient_funds;
      case WalletErrorType.insufficientFeeAsset:
        return t.wallet_errors_insufficient_fee_asset;
      case WalletErrorType.invalidAddress:
        return t.wallet_errors_invalid_address;
      case WalletErrorType.networkError:
        return t.wallet_errors_connection_failed;
      case WalletErrorType.transactionFailed:
        return t.wallet_errors_tx_cannot_finalize;
      case WalletErrorType.invalidAsset:
        return t.wallet_errors_invalid_asset;
      case WalletErrorType.invalidAmount:
        return t.wallet_errors_invalid_amount;
      case WalletErrorType.connectionError:
        return t.wallet_errors_connection;
      case WalletErrorType.sdkError:
        return t.wallet_errors_internal;
      case WalletErrorType.submissionUnknown:
        return t.wallet_errors_submission_unknown;
      case WalletErrorType.feeLimitExceeded:
        return t.wallet_errors_fee_changed;
      case WalletErrorType.amountChanged:
        return t.wallet_errors_amount_changed;
      case WalletErrorType.draftStale:
        return t.wallet_errors_draft_stale;
    }
  }
}
