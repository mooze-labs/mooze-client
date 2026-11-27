import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/visibility_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/wallet_holdings_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/allocation_bar.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// A ring that shows the share of each holding in the total, the round
/// sibling of [AllocationBar].
///
/// Each part keeps the color of its asset. A share above 0 sweeps at least
/// [minSweep], so a small holding stays visible next to a large one, and
/// two parts leave [gap] between them. [center] sits in the hole.
class AllocationDonut extends StatelessWidget {
  const AllocationDonut({
    super.key,
    required this.segments,
    this.size = 176,
    this.thickness = 18,
    this.center,
  });

  final List<AllocationSegment> segments;
  final double size;
  final double thickness;
  final Widget? center;

  /// Angle between two parts, in radians.
  static const double gap = 0.06;

  /// Smallest angle of a part with a share above 0, in radians.
  static const double minSweep = 0.14;

  /// Returns the angle of each part of [shares], in radians.
  ///
  /// The parts and their gaps close the ring. Shares that would sweep less
  /// than [minSweep] get [minSweep]; the other parts share the rest by
  /// their shares. One share fills the ring, with no gap.
  static List<double> sweepsFor(List<double> shares) {
    if (shares.length == 1) return [2 * math.pi];
    final usable = 2 * math.pi - gap * shares.length;
    final small = [for (final share in shares) share * usable < minSweep];
    final reserved = minSweep * small.where((isSmall) => isSmall).length;
    final largeTotal = [
      for (var i = 0; i < shares.length; i++)
        if (!small[i]) shares[i],
    ].fold<double>(0, (sum, share) => sum + share);
    return [
      for (var i = 0; i < shares.length; i++)
        small[i]
            ? minSweep
            : (usable - reserved) *
                  (largeTotal == 0 ? 0 : shares[i] / largeTotal),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _DonutPainter(segments, thickness),
        child: center == null ? null : Center(child: center),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter(this.segments, this.thickness);

  final List<AllocationSegment> segments;
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    if (segments.isEmpty) return;
    final rect = (Offset.zero & size).deflate(thickness / 2);
    final sweeps = AllocationDonut.sweepsFor([
      for (final segment in segments) segment.share,
    ]);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness;
    // From the top, clockwise, as a clock reads.
    var start = -math.pi / 2;
    for (var i = 0; i < segments.length; i++) {
      paint.color = segments[i].color;
      canvas.drawArc(rect, start, sweeps[i], false, paint);
      start += sweeps[i] + (segments.length > 1 ? AllocationDonut.gap : 0);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.thickness != thickness ||
      !_sameSegments(oldDelegate.segments, segments);

  static bool _sameSegments(
    List<AllocationSegment> a,
    List<AllocationSegment> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].share != b[i].share || a[i].color != b[i].color) return false;
    }
    return true;
  }
}

/// The allocation of the wallet as a ring, with a key of each holding: its
/// share and its value. A wide tablet shows it below the balance.
///
/// The largest holding fills the hole. A hidden balance hides the
/// composition, as the bar does: equal neutral parts and masked values.
class AllocationDonutCard extends ConsumerWidget {
  const AllocationDonutCard({super.key});

  static const String _mask = '•••';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final holdings = ref
        .watch(walletHoldingsProvider)
        .valueOrNull
        ?.fold((_) => null, (holdings) => holdings);
    // `isVisibleProvider` is true when the balance is hidden.
    final isHidden = ref.watch(isVisibleProvider);

    // Shares of the total fiat value, largest first, as the bar.
    final valued = [
      for (final holding in holdings ?? const <WalletHolding>[])
        if ((holding.fiatValue ?? 0) > 0) holding,
    ]..sort((a, b) => b.fiatValue!.compareTo(a.fiatValue!));
    final total = valued.fold<double>(0, (sum, h) => sum + h.fiatValue!);
    if (total <= 0) return const SizedBox.shrink();

    final percent = NumberFormat(
      '0.0',
      Localizations.localeOf(context).toString(),
    );
    String shareOf(WalletHolding holding) => isHidden
        ? _mask
        : '${percent.format(holding.fiatValue! / total * 100)}%';

    final textTheme = context.textTheme;
    final largest = valued.first;
    return GlassPanel(
      borderRadius: AppSurfaces.panelRadius,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            AllocationDonut(
              segments: [
                for (final holding in valued)
                  AllocationSegment(
                    share: isHidden
                        ? 1 / valued.length
                        : holding.fiatValue! / total,
                    color: isHidden
                        ? AppSurfaces.hairline(context)
                        : allocationColor(holding.asset),
                  ),
              ],
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    shareOf(largest),
                    style: textTheme.titleLarge?.copyWith(
                      color: context.colors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    largest.asset.ticker,
                    style: textTheme.bodySmall?.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, holding) in valued.indexed) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _KeyRow(
                      color: allocationColor(holding.asset),
                      label: holding.asset.ticker,
                      share: shareOf(holding),
                      value: isHidden ? _mask : holding.formattedFiatValue,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One holding in the key of the ring: its color, its ticker, its share
/// and its value.
class _KeyRow extends StatelessWidget {
  const _KeyRow({
    required this.color,
    required this.label,
    required this.share,
    required this.value,
  });

  final Color color;
  final String label;
  final String share;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = context.textTheme;
    final figures = const [FontFeature.tabularFigures()];
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: textTheme.bodyMedium?.copyWith(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              share,
              style: textTheme.bodyMedium?.copyWith(
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w600,
                fontFeatures: figures,
              ),
            ),
            Text(
              value,
              style: textTheme.bodySmall?.copyWith(
                color: context.colors.textSecondary,
                fontFeatures: figures,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
