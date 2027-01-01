import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/performance/frame_pace.dart';

void main() {
  const fast = Duration(milliseconds: 6);
  const slow = Duration(milliseconds: 30);

  late FramePace pace;
  setUp(() => pace = FramePace());

  /// Draws [count] frames and returns the measure of the last one.
  FramePaceWindow? draw(Duration raster, [int count = FramePace.frames]) {
    FramePaceWindow? last;
    for (var i = 0; i < count; i++) {
      last = pace.add(raster);
    }
    return last;
  }

  test('measures nothing before the window is full', () {
    expect(draw(slow, FramePace.frames - 1), isNull);
    expect(pace.add(slow), isNotNull);
  });

  test('a device at 30 frames a second is slow', () {
    final window = draw(slow)!;
    expect(window.isSlow, isTrue);
    expect(window.median, slow);
    expect(window.slowShare, 1);
  });

  test('a device that keeps up is not', () {
    final window = draw(fast)!;
    expect(window.isSlow, isFalse);
    expect(window.slowShare, 0);
  });

  test('the slower the device, the fewer frames it takes', () {
    int framesUntilMeasured(Duration raster) {
      final pace = FramePace();
      var frames = 1;
      while (pace.add(raster) == null) {
        frames++;
      }
      return frames;
    }

    // 20 frames a second: two seconds of drawing.
    expect(framesUntilMeasured(const Duration(milliseconds: 50)), 40);
    // 2 frames a second: a handful still tells.
    expect(
      framesUntilMeasured(const Duration(milliseconds: 500)),
      FramePace.minFrames,
    );
  });

  test('one frame that hangs does not make a window', () {
    expect(pace.add(const Duration(seconds: 5)), isNull);
    expect(draw(fast, FramePace.minFrames - 1)!.isSlow, isFalse);
  });

  test('a few heavy frames do not make a slow device', () {
    draw(slow, FramePace.frames ~/ 2);
    final window = draw(fast, FramePace.frames - FramePace.frames ~/ 2)!;
    expect(window.isSlow, isFalse);
    expect(window.slowShare, 0.5);
  });

  test('each window starts from nothing', () {
    expect(draw(slow)!.isSlow, isTrue);
    expect(draw(fast)!.isSlow, isFalse);
  });
}
