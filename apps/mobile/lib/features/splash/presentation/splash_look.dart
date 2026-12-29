import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:mooze_mobile/themes/generated/app_palette.dart';
import 'package:mooze_mobile/themes/motion.dart';

/// What the launch screen shows: the app background, the ribbons over the
/// whole screen and the logo in its middle, in the light or dark mode of
/// the system.
///
/// The native launch screens draw the same, and the first Flutter frame
/// takes over from them unseen. Keep them in step:
/// - Android: `res/drawable/splash_icon.xml`, `res/values*/colors.xml` and
///   the ribbons of `res/drawable-nodpi` and `res/drawable-night-nodpi`;
/// - iOS: the `LaunchBackground` color and the `LaunchImage` and
///   `LaunchRibbons` images of `Assets.xcassets`.
///
/// The images are drawn as [paintSplashLogo] and [paintSplashRibbons] draw,
/// the ribbons composed over the background of each mode.
///
/// The launch screen of Android 12+ takes only a color and an icon: there
/// the ribbons fade in once Flutter draws, see [SplashRibbons].
abstract final class SplashLook {
  static const logoAsset = 'assets/logos/logo_primary.svg';
  static const ribbonsAsset = 'assets/images/splash/background_image.svg';

  /// The artwork is 264 x 53. At 36 high it fits the 192 dp circle of the
  /// Android 12+ launch icon, which crops anything outside.
  static const logoSize = Size(264 * 36 / 53, 36);

  static Color background(Brightness brightness) =>
      brightness == Brightness.dark
      ? AppPaletteDark.surfaceDim
      : AppPaletteLight.surfaceDim;

  static Color logo(Brightness brightness) => brightness == Brightness.dark
      ? AppPaletteDark.onPrimary
      : AppPaletteLight.primary;
}

/// The art of the launch screen, decoded before the first frame: an
/// `SvgPicture` would draw it a frame late, after a frame without it.
abstract final class SplashArt {
  static PictureInfo? _logo;
  static PictureInfo? _ribbons;
  static bool _ribbonsShownNatively = false;

  /// The decoded logo, once [preload] is done.
  static PictureInfo? get logo => _logo;

  /// The decoded ribbons, once [preload] is done.
  static PictureInfo? get ribbons => _ribbons;

  /// Whether the native launch screen showed the ribbons: iOS and Android
  /// before 12 do.
  static bool get ribbonsShownNatively => _ribbonsShownNatively;

  /// How the ribbons fit the display, as the native launch screen fits
  /// them: the launch background of older Android can only stretch them;
  /// elsewhere they cover it, as designed.
  static BoxFit get ribbonsFit =>
      defaultTargetPlatform == TargetPlatform.android && _ribbonsShownNatively
      ? BoxFit.fill
      : BoxFit.cover;

  /// How far the ribbons have faded in: 1 where the native launch screen
  /// showed them. Kept for the run, so they fade in once.
  static final ribbonsReveal = ValueNotifier<double>(0);

  /// Decodes the art and reads whether the native launch screen showed the
  /// ribbons. Art that fails to decode stays null, and the splash then
  /// draws the logo a frame late, or no ribbons.
  static Future<void> preload() async {
    final (logo, ribbons, shownNatively) = await (
      _decode(SplashLook.logoAsset),
      _decode(SplashLook.ribbonsAsset),
      _nativeLaunchShowsRibbons(),
    ).wait;
    _logo ??= logo;
    _ribbons ??= ribbons;
    _ribbonsShownNatively = shownNatively;
    if (shownNatively) ribbonsReveal.value = 1;
  }

  static Future<PictureInfo?> _decode(String asset) async {
    try {
      return await vg.loadPicture(SvgAssetLoader(asset), null);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _nativeLaunchShowsRibbons() async {
    if (kIsWeb) return false;
    if (Platform.isIOS) return true;
    if (!Platform.isAndroid) return false;
    try {
      return (await DeviceInfoPlugin().androidInfo).version.sdkInt < 31;
    } catch (_) {
      // Unknown: as on Android 12+, the ribbons fade in.
      return false;
    }
  }

  /// Sets whether the native launch screen showed the ribbons, and the
  /// fade-in to match.
  @visibleForTesting
  static void debugSetRibbonsShownNatively(bool shownNatively) {
    _ribbonsShownNatively = shownNatively;
    ribbonsReveal.value = shownNatively ? 1 : 0;
  }
}

/// Paints [logo] in [color], centered in [size] and as large as fits.
void paintSplashLogo(Canvas canvas, Size size, PictureInfo logo, Color color) {
  final scale = math.min(
    size.width / logo.size.width,
    size.height / logo.size.height,
  );
  canvas
    ..save()
    ..translate(
      (size.width - logo.size.width * scale) / 2,
      (size.height - logo.size.height * scale) / 2,
    )
    ..scale(scale)
    ..saveLayer(
      Offset.zero & logo.size,
      Paint()..colorFilter = ColorFilter.mode(color, BlendMode.srcIn),
    )
    ..drawPicture(logo.picture)
    ..restore()
    ..restore();
}

/// The logo of the launch screen, at [SplashLook.logoSize].
class SplashLogoMark extends StatelessWidget {
  const SplashLogoMark({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final logo = SplashArt.logo;
    if (logo == null) {
      return SvgPicture.asset(
        SplashLook.logoAsset,
        width: SplashLook.logoSize.width,
        height: SplashLook.logoSize.height,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
    }
    return CustomPaint(
      size: SplashLook.logoSize,
      painter: _LogoPainter(logo, color),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.logo, this.color);

  final PictureInfo logo;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) =>
      paintSplashLogo(canvas, size, logo, color);

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.logo != logo || old.color != color;
}

/// Paints [ribbons] over [area], filling or covering it as [fit] says.
void paintSplashRibbons(
  Canvas canvas,
  Rect area,
  PictureInfo ribbons,
  BoxFit fit,
) {
  assert(fit == BoxFit.fill || fit == BoxFit.cover);
  final art = ribbons.size;
  final scaleX = area.width / art.width;
  final scaleY = area.height / art.height;
  final cover = math.max(scaleX, scaleY);
  final (x, y) = fit == BoxFit.fill ? (scaleX, scaleY) : (cover, cover);
  canvas
    ..save()
    ..translate(
      area.center.dx - art.width * x / 2,
      area.center.dy - art.height * y / 2,
    )
    ..scale(x, y)
    ..drawPicture(ribbons.picture)
    ..restore();
}

/// The ribbons of the launch screen over the whole display, fitted as the
/// native launch screen fits them ([SplashArt.ribbonsFit]).
///
/// Where the native launch screen had none, on Android 12+, they fade in
/// once over [Motion.durationSlow]; with reduced motion they show at once.
class SplashRibbons extends StatefulWidget {
  const SplashRibbons({super.key});

  @override
  State<SplashRibbons> createState() => _SplashRibbonsState();
}

class _SplashRibbonsState extends State<SplashRibbons>
    with SingleTickerProviderStateMixin {
  AnimationController? _fade;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reveal = SplashArt.ribbonsReveal;
    if (_fade != null || reveal.value >= 1) return;
    if (Motion.isReduced(context)) {
      reveal.value = 1;
      return;
    }
    final fade = AnimationController(
      vsync: this,
      duration: Motion.durationSlow,
      value: reveal.value,
    );
    fade
      ..addListener(
        () => reveal.value = Motion.curveEnter.transform(fade.value),
      )
      ..forward();
    _fade = fade;
  }

  @override
  void dispose() {
    _fade?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ribbons = SplashArt.ribbons;
    if (ribbons == null) return const SizedBox.shrink();
    final area = Rect.fromLTWH(
      0,
      0,
      MediaQuery.sizeOf(context).width,
      MediaQuery.sizeOf(context).height + _barBelow(context),
    );
    return IgnorePointer(
      child: ValueListenableBuilder<double>(
        valueListenable: SplashArt.ribbonsReveal,
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _RibbonsPainter(ribbons, area, SplashArt.ribbonsFit),
          ),
        ),
      ),
    );
  }
}

class _RibbonsPainter extends CustomPainter {
  const _RibbonsPainter(this.ribbons, this.area, this.fit);

  final PictureInfo ribbons;
  final Rect area;
  final BoxFit fit;

  @override
  void paint(Canvas canvas, Size size) {
    // The display may reach below the view, under the navigation bar.
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    paintSplashRibbons(canvas, area, ribbons, fit);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RibbonsPainter old) =>
      old.ribbons != ribbons || old.area != area || old.fit != fit;
}

/// Taller than any navigation bar.
const double _maxBarHeight = 80;

/// The navigation bar under the Flutter view, if the view stops above it.
double _barBelow(BuildContext context) {
  final view = View.of(context);
  final displayHeight = view.display.size.height / view.devicePixelRatio;
  final below = displayHeight - MediaQuery.sizeOf(context).height;
  final fromDisplayTop = MediaQuery.viewPaddingOf(context).top > 0;
  return fromDisplayTop && below > 0 && below <= _maxBarHeight ? below : 0;
}

/// Centers [child] where the native launch screen draws the logo: in the
/// middle of the display.
///
/// The launch screen covers the whole display. Below Android 15 the Flutter
/// view starts under the status bar but can stop above the navigation bar:
/// centered in the view, the logo would rise by half that bar when Flutter
/// takes over. A gap of more than a bar, as in split screen, is not a bar
/// and the logo stays in the middle of the view.
class SplashDisplayCenter extends StatelessWidget {
  const SplashDisplayCenter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: _barBelow(context)),
      child: Center(child: child),
    );
  }
}
