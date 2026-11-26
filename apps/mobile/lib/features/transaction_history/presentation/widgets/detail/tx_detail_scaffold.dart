import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/motion/staggered_entrance.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

/// Page shell of the transaction detail screen.
///
/// The page is the backdrop of the main screens with the detail artwork on
/// top: a soft brand light behind the hero and thin light sweeps across the
/// upper screen. The app bar paints its slice of the same background, so
/// the bar and the page read as one surface without a seam.
///
/// The page fills the screen in two zones. The [hero] zone takes the free
/// height and centers the hero in it, so a short transaction has no blank
/// lower half. The [sections] stack below it as one group, near the thumb.
/// A long transaction scrolls, and the hero zone then shrinks to its
/// content. A card that resizes with an animation never squeezes the hero
/// (see [_HeroOverSections]). The page enters with a short staggered fade-and-rise, once per
/// transaction in an app session.
class TxDetailScaffold extends StatelessWidget {
  const TxDetailScaffold({
    super.key,
    required this.title,
    required this.entranceKey,
    required this.hero,
    required this.sections,
    this.actions,
  });

  final String title;

  /// Actions of the app bar, such as a menu.
  final List<Widget>? actions;

  /// Identifies the transaction, so its entrance plays once per session.
  final Object entranceKey;

  final Widget hero;

  final List<Widget> sections;

  /// Side margin of the content.
  static const double gutter = 20;

  /// Space above and below the hero when the zone has no free height.
  static const double _heroInset = 12;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(title),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: context.colors.textPrimary,
        actions: actions,
        // The bar starts at the top of the screen, like the page layer, so
        // both paint the same background.
        flexibleSpace: const _PageBackground(),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: _PageBackground()),
          SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, viewport) {
                final padding = EdgeInsets.fromLTRB(
                  gutter,
                  0,
                  gutter,
                  16 + MediaQuery.paddingOf(context).bottom,
                );
                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: padding,
                        child: _HeroOverSections(
                          minHeight: viewport.hasBoundedHeight
                              ? math.max(
                                  0,
                                  viewport.maxHeight - padding.vertical,
                                )
                              : 0,
                          heroInset: _heroInset,
                          hero: StaggeredEntrance(
                            sessionKey: ('hero', entranceKey),
                            crossAxisAlignment: CrossAxisAlignment.center,
                            sections: [hero],
                          ),
                          sections: StaggeredEntrance(
                            sessionKey: entranceKey,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            sections: sections,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The [hero] centered in the free height above the [sections], which sit
/// at the bottom. The page is at least [minHeight] tall; a taller content
/// makes it taller, and the hero zone then holds the hero and its insets.
///
/// The sections are measured at the size they have now. A card that
/// resizes with an animation, as the status card when the status changes,
/// is still at its old height during the animation. A sliver that fills
/// the remaining height measures by intrinsic heights, which give the end
/// of the animation: the hero zone took the height the card still had, and
/// the hero was squeezed and jumped for the length of the animation.
class _HeroOverSections extends MultiChildRenderObjectWidget {
  _HeroOverSections({
    required this.minHeight,
    required this.heroInset,
    required Widget hero,
    required Widget sections,
  }) : super(children: [hero, sections]);

  final double minHeight;

  /// Space above and below the hero when the zone has no free height.
  final double heroInset;

  @override
  _RenderHeroOverSections createRenderObject(BuildContext context) =>
      _RenderHeroOverSections(minHeight: minHeight, heroInset: heroInset);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeroOverSections renderObject,
  ) {
    renderObject
      ..minHeight = minHeight
      ..heroInset = heroInset;
  }
}

class _HeroOverSectionsParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderHeroOverSections extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _HeroOverSectionsParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _HeroOverSectionsParentData
        > {
  _RenderHeroOverSections({
    required double minHeight,
    required double heroInset,
  }) : _minHeight = minHeight,
       _heroInset = heroInset;

  double _minHeight;
  set minHeight(double value) {
    if (value == _minHeight) return;
    _minHeight = value;
    markNeedsLayout();
  }

  double _heroInset;
  set heroInset(double value) {
    if (value == _heroInset) return;
    _heroInset = value;
    markNeedsLayout();
  }

  RenderBox get _hero => firstChild!;
  RenderBox get _sections => lastChild!;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _HeroOverSectionsParentData) {
      child.parentData = _HeroOverSectionsParentData();
    }
  }

  /// The hero, centered across, sized to its content.
  BoxConstraints _heroConstraints(double width) =>
      BoxConstraints(maxWidth: width);

  /// The sections, across the full width.
  BoxConstraints _sectionsConstraints(double width) =>
      BoxConstraints.tightFor(width: width);

  double _height(double hero, double sections) =>
      math.max(_minHeight, hero + 2 * _heroInset + sections);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final width = constraints.maxWidth;
    final hero = _hero.getDryLayout(_heroConstraints(width));
    final sections = _sections.getDryLayout(_sectionsConstraints(width));
    return constraints.constrain(
      Size(width, _height(hero.height, sections.height)),
    );
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    _hero.layout(_heroConstraints(width), parentUsesSize: true);
    _sections.layout(_sectionsConstraints(width), parentUsesSize: true);
    final hero = _hero.size;
    final sections = _sections.size;
    size = constraints.constrain(
      Size(width, _height(hero.height, sections.height)),
    );

    final sectionsTop = size.height - sections.height;
    (_hero.parentData! as _HeroOverSectionsParentData).offset = Offset(
      (width - hero.width) / 2,
      (sectionsTop - hero.height) / 2,
    );
    (_sections.parentData! as _HeroOverSectionsParentData).offset = Offset(
      0,
      sectionsTop,
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _hero.getMinIntrinsicWidth(double.infinity),
    _sections.getMinIntrinsicWidth(double.infinity),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => math.max(
    _hero.getMaxIntrinsicWidth(double.infinity),
    _sections.getMaxIntrinsicWidth(double.infinity),
  );

  @override
  double computeMinIntrinsicHeight(double width) => _height(
    _hero.getMinIntrinsicHeight(width),
    _sections.getMinIntrinsicHeight(width),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _height(
    _hero.getMaxIntrinsicHeight(width),
    _sections.getMaxIntrinsicHeight(width),
  );

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// The screen backdrop with the detail artwork on top, both measured from
/// the top of the screen.
class _PageBackground extends StatelessWidget {
  const _PageBackground();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [const AppBackdrop()]),
    );
  }
}
