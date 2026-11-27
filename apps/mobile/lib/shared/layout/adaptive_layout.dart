import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The layout of the screens by the width they get.
///
/// Phones keep their layout: every value here leaves a width below
/// [medium] exactly as it was. A tablet keeps the content of a screen at a
/// readable width, centred, and from [expanded] a dashboard splits into two
/// columns. The breakpoints follow the Material window size classes.
abstract final class AdaptiveLayout {
  /// From this width the content stops following the full width: tablets
  /// in portrait, foldables open.
  static const double medium = 600;

  /// From this width a dashboard has two columns: tablets in landscape,
  /// large tablets in portrait.
  static const double expanded = 840;

  /// Widest content of one column: a list or a dashboard below [expanded].
  static const double singleColumnWidth = 640;

  /// Widest content of two columns.
  static const double twoColumnWidth = 1040;

  /// Widest content of a form or a transactional flow, as the Pix area.
  static const double formWidth = 560;

  /// Widest a floating sheet gets: the 640 of a Material 3 bottom sheet,
  /// less the side margins of a glass sheet inside it.
  static const double sheetWidth = 616;

  /// Space between two columns.
  static const double columnGap = 32;

  /// Side margin of the content of a phone.
  static const double phoneGutter = 20;

  /// Least side margin of the content of a tablet: a tablet a little
  /// narrower than its content keeps more air at its edges than a phone.
  static const double tabletGutter = 32;

  /// Side margin that keeps the content of a screen [width] wide at most
  /// [maxWidth] and centred, and never below [gutter], the margin of a
  /// phone, or below [tabletGutter] on a tablet. A phone gets [gutter].
  static double gutterFor(
    double width, {
    required double maxWidth,
    double gutter = phoneGutter,
  }) {
    final floor = width >= medium ? math.max(gutter, tabletGutter) : gutter;
    return math.max(floor, (width - maxWidth) / 2);
  }

  /// Whether a dashboard on this screen shows two columns.
  static bool twoColumns(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= expanded;
}

/// Keeps [child] at most [maxWidth] wide, centred in the width it gets.
///
/// The child keeps its own phone margin inside: on a tablet narrower than
/// [maxWidth] it gets the rest of the tablet margin around it. On a phone it
/// takes the whole width as before: the padding is zero, and stays in the
/// tree, so a rotation across the limit keeps the state of the child.
class AdaptiveWidth extends StatelessWidget {
  const AdaptiveWidth({super.key, required this.maxWidth, required this.child});

  final double maxWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // An unbounded width has no room to share: no padding.
        final width = constraints.hasBoundedWidth ? constraints.maxWidth : 0.0;
        final side = math.max(
          (width - maxWidth) / 2,
          width >= AdaptiveLayout.medium
              ? AdaptiveLayout.tabletGutter - AdaptiveLayout.phoneGutter
              : 0.0,
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: math.max(0.0, side)),
          child: child,
        );
      },
    );
  }
}
