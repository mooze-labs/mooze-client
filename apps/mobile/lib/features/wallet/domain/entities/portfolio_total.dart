import 'package:flutter/foundation.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// The total of the wallet in one unit (fiat, BTC or sats), and the held
/// assets it leaves out.
///
/// A held asset without a usable price is never counted as zero in
/// silence: it is listed in [missingAssets], so the total can say that it
/// is partial and what it leaves out.
@immutable
class PortfolioTotal<T extends Object> {
  const PortfolioTotal(this.value, {this.missingAssets = const []});

  /// The sum of the held assets that have a price, or null when the wallet
  /// holds assets and none of them has one: there is no figure to show.
  final T? value;

  /// Held assets left out of [value] because their price is unavailable,
  /// in the order of the wallet's asset list.
  final List<Asset> missingAssets;

  /// Whether [value] leaves out a held asset.
  bool get isPartial => missingAssets.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is PortfolioTotal<T> &&
      other.value == value &&
      listEquals(other.missingAssets, missingAssets);

  @override
  int get hashCode => Object.hash(value, Object.hashAll(missingAssets));

  @override
  String toString() => 'PortfolioTotal($value, missing: $missingAssets)';
}
