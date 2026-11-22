import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

enum WalletErrorType {
  insufficientFunds,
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
    ServiceFailureKind.general => general(failure.message),
  };

  final WalletErrorType type;
  final String? customDescription;

  /// Locale-agnostic fallback used in logs / toString. UI should call [localize].
  String get description {
    if (customDescription != null) {
      return '${_getDefaultDescription(type)}: $customDescription';
    }
    return _getDefaultDescription(type);
  }

  /// Returns the user-facing localized message via ARB.
  String localize(BuildContext context) {
    final base = _localizedDescription(context, type);
    if (customDescription != null) {
      return '$base: $customDescription';
    }
    return base;
  }

  @override
  String toString() {
    return 'WalletError(type: $type, description: $description, customDescription: $customDescription)';
  }

  String _getDefaultDescription(WalletErrorType type) {
    switch (type) {
      case WalletErrorType.insufficientFunds:
        return 'Fundos insuficientes na carteira.';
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
    }
  }

  String _localizedDescription(BuildContext context, WalletErrorType type) {
    final t = AppLocalizations.of(context);
    switch (type) {
      case WalletErrorType.insufficientFunds:
        return t.wallet_errors_insufficient_funds;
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
    }
  }
}
