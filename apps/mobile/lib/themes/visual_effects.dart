import 'package:flutter/material.dart';

/// Tells the widgets below whether to draw the light effects: no blur, no
/// shadows and no fades, for a device whose graphics do not keep up.
///
/// Without one above, every effect is on.
class VisualEffects extends InheritedWidget {
  const VisualEffects({super.key, required this.light, required super.child});

  final bool light;

  static bool isLight(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VisualEffects>()?.light ??
      false;

  /// The page transitions of the app. With the light effects, Android slides
  /// the new page with no fade: a page that fades is drawn apart and then
  /// blended, on every frame. iOS keeps its own, which does not fade and
  /// carries the back gesture.
  static PageTransitionsTheme pageTransitions(BuildContext context) =>
      isLight(context)
      ? PageTransitionsTheme(
          builders: {
            ...const PageTransitionsTheme().builders,
            TargetPlatform.android: const _SlidePageTransitionsBuilder(),
          },
        )
      : const PageTransitionsTheme();

  @override
  bool updateShouldNotify(VisualEffects oldWidget) => light != oldWidget.light;
}

/// Brings the new page in from the end of the screen, over the old one.
class _SlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _SlidePageTransitionsBuilder();

  static final _slide = Tween(
    begin: const Offset(1, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Easing.standardDecelerate));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => SlideTransition(
    position: animation.drive(_slide),
    textDirection: Directionality.of(context),
    child: child,
  );
}
