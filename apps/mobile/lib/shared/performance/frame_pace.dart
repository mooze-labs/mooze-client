/// How long the graphics work of a run of frames took.
class FramePaceWindow {
  const FramePaceWindow({required this.median, required this.slowShare});

  /// The time of the frame in the middle, from the fastest to the slowest.
  final Duration median;

  /// The part of the frames that took [FramePace.slowFrame] or more, from
  /// 0 to 1.
  final double slowShare;

  /// Whether most of the frames were slow. A few heavy ones, as when a
  /// screen opens, do not make a slow device.
  bool get isSlow => slowShare >= FramePace.slowShareLimit;
}

/// Measures whether the device keeps up with the drawing of the app, in
/// windows of [frames] frames, or of [span] of drawing where it takes that
/// long to draw fewer: the slowest device must not wait the longest.
///
/// It takes the raster time of each frame: the work that blurs and shadows
/// cost. The time to build the widgets does not count, since lighter
/// effects would not change it.
class FramePace {
  /// Frames in a window.
  static const frames = 60;

  /// Drawing time that ends a window of fewer frames.
  static const span = Duration(seconds: 2);

  /// The fewest frames in a window, so that one that hangs is not enough.
  static const minFrames = 10;

  /// A frame that takes this long leaves the app under 40 frames a second.
  static const slowFrame = Duration(milliseconds: 25);

  /// The part of slow frames that makes a window slow.
  static const slowShareLimit = 2 / 3;

  final List<Duration> _times = [];
  Duration _drawn = Duration.zero;

  /// Adds the [raster] time of a frame. Returns the measure of the window
  /// that it completes, or null.
  FramePaceWindow? add(Duration raster) {
    _times.add(raster);
    _drawn += raster;
    final count = _times.length;
    if (count < frames && (count < minFrames || _drawn < span)) return null;
    _times.sort();
    final window = FramePaceWindow(
      median: _times[count ~/ 2],
      slowShare: _times.where((time) => time >= slowFrame).length / count,
    );
    _times.clear();
    _drawn = Duration.zero;
    return window;
  }
}
