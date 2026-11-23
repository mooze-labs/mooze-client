import 'package:flutter/widgets.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import 'payment_request_provider.dart';

export 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart'
    show QrValidationErrorCode;

/// Service for validating QR code data across different blockchain networks
class QrValidationResult {
  final bool isValid;
  final QrValidationErrorCode? errorCode;
  final String? cleanedData;

  const QrValidationResult({
    required this.isValid,
    this.errorCode,
    this.cleanedData,
  });

  factory QrValidationResult.valid(String cleanedData) {
    return QrValidationResult(isValid: true, cleanedData: cleanedData);
  }

  factory QrValidationResult.invalid(QrValidationErrorCode code) {
    return QrValidationResult(isValid: false, errorCode: code);
  }

  /// The verdict on [request]: a valid one carries its canonical form.
  factory QrValidationResult.of(ParsedPaymentRequest request) {
    return switch (request) {
      ValidPaymentRequest(:final canonical) => QrValidationResult.valid(
        canonical,
      ),
      InvalidPaymentRequest(:final error) => QrValidationResult.invalid(error),
    };
  }

  String localize(BuildContext context) {
    final t = AppLocalizations.of(context);
    switch (errorCode) {
      case QrValidationErrorCode.empty:
        return t.qr_validation_empty;
      case QrValidationErrorCode.unrecognized:
        return t.qr_validation_unrecognized;
      case QrValidationErrorCode.liquidInvalid:
        return t.qr_validation_liquid_invalid;
      case QrValidationErrorCode.liquidFormatError:
        return t.qr_validation_liquid_format_error;
      case QrValidationErrorCode.bitcoinInvalid:
        return t.qr_validation_bitcoin_invalid;
      case QrValidationErrorCode.bitcoinFormatError:
        return t.qr_validation_bitcoin_format_error;
      case QrValidationErrorCode.lightningUnsupported:
        return t.qr_validation_lightning_unsupported;
      case QrValidationErrorCode.unsupportedAsset:
        return t.qr_validation_unsupported_asset;
      case QrValidationErrorCode.invalidAmount:
        return t.qr_validation_invalid_amount;
      case QrValidationErrorCode.unsupportedRequirement:
        return t.qr_validation_unsupported_requirement;
      case null:
        return t.qr_validation_invalid_default;
    }
  }
}

class QrValidationService {
  /// Validates scanned, pasted or linked data with the one parser of
  /// payment requests ([parsePaymentRequest]).
  ///
  /// A valid result carries the data in its canonical form as
  /// `cleanedData`. Lightning is refused here, with its own message.
  static QrValidationResult validateQrData(String raw) =>
      QrValidationResult.of(parseSendInput(raw));
}
