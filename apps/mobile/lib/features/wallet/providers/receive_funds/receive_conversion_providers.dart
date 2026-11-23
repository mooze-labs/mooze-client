import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Enum for conversion types when receiving
enum ReceiveConversionType { asset, sats, fiat }

/// Provider for the final value in asset (used for QR code and validations),
/// as plain text whatever the locale: `10.5`, never `10,5`. Empty for no
/// amount.
final receiveAmountProvider = StateProvider<String>((ref) => '');

/// Provider for the current conversion type
final receiveConversionTypeProvider = StateProvider<ReceiveConversionType>(
  (ref) => ReceiveConversionType.fiat,
);

/// Provider for the loading state of conversions
final receiveConversionLoadingProvider = StateProvider<bool>((ref) => false);

/// Separate controllers for each conversion type
final receiveAssetValueProvider = StateProvider<String>((ref) => '');
final receiveSatsValueProvider = StateProvider<String>((ref) => '');
final receiveFiatValueProvider = StateProvider<String>((ref) => '');
