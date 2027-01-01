import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/settings/domain/entities/visual_effects_setting.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/visual_effects_provider.dart';
import 'package:mooze_mobile/shared/logging/structured_logger.dart';
import 'package:mooze_mobile/shared/performance/frame_pace.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late _Logger logger;

  Future<ProviderContainer> open({
    Map<String, Object> stored = const {},
    bool measures = true,
  }) async {
    SharedPreferences.setMockInitialValues(stored);
    prefs = await SharedPreferences.getInstance();
    logger = _Logger();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        loggerProvider.overrideWithValue(logger),
        measuresFramePaceProvider.overrideWithValue(measures),
      ],
    );
    addTearDown(container.dispose);
    container.listen(visualEffectsProvider, (_, _) {});
    return container;
  }

  /// Reports [windows] windows of frames that took [raster] each, as the
  /// engine does.
  void draw(Duration raster, {int windows = 1}) {
    final micros = raster.inMicroseconds;
    binding.platformDispatcher.onReportTimings?.call([
      for (var i = 0; i < windows * FramePace.frames; i++)
        FrameTiming(
          vsyncStart: 0,
          buildStart: 0,
          buildFinish: 0,
          rasterStart: 0,
          rasterFinish: micros,
          rasterFinishWallTime: micros,
        ),
    ]);
  }

  const slow = Duration(milliseconds: 30);
  const fast = Duration(milliseconds: 6);

  bool light(ProviderContainer c) => c.read(visualEffectsProvider).light;

  test('starts with every effect, and decides by itself', () async {
    final c = await open();
    expect(
      c.read(visualEffectsProvider).setting,
      VisualEffectsSetting.automatic,
    );
    expect(light(c), isFalse);
  });

  test('a slow device gets the light effects, and keeps them', () async {
    final c = await open();

    draw(slow);
    expect(light(c), isFalse, reason: 'one slow moment is not a slow device');
    draw(slow);
    expect(light(c), isTrue);

    final next = await open(
      stored: {for (final k in prefs.getKeys()) k: prefs.get(k)!},
    );
    expect(light(next), isTrue, reason: 'the next launch starts with them');
  });

  test('two slow moments apart do not count', () async {
    final c = await open();
    draw(slow);
    draw(fast);
    draw(slow);
    expect(light(c), isFalse);
  });

  test('a device that keeps up keeps every effect', () async {
    final c = await open();
    draw(fast, windows: 10);
    expect(light(c), isFalse);
  });

  test('the choice of the user wins over the measure', () async {
    final c = await open();
    final effects = c.read(visualEffectsProvider.notifier);

    await effects.choose(VisualEffectsSetting.full);
    draw(slow, windows: 4);
    expect(light(c), isFalse);

    await effects.choose(VisualEffectsSetting.light);
    draw(fast, windows: 4);
    expect(light(c), isTrue);
  });

  test('the choice survives the next launch', () async {
    for (final setting in VisualEffectsSetting.values) {
      final c = await open();
      await c.read(visualEffectsProvider.notifier).choose(setting);
      final next = await open(
        stored: {for (final k in prefs.getKeys()) k: prefs.get(k)!},
      );
      expect(next.read(visualEffectsProvider).setting, setting);
    }
  });

  test('back to automatic, the device is measured again', () async {
    final c = await open();
    final effects = c.read(visualEffectsProvider.notifier);
    draw(slow, windows: 2);
    await effects.choose(VisualEffectsSetting.full);

    await effects.choose(VisualEffectsSetting.automatic);
    expect(light(c), isFalse);
    draw(slow, windows: 2);
    expect(light(c), isTrue);
  });

  test('automatic again changes nothing while it is the choice', () async {
    final c = await open();
    draw(slow, windows: 2);
    await c
        .read(visualEffectsProvider.notifier)
        .choose(VisualEffectsSetting.automatic);
    expect(light(c), isTrue);
  });

  test('a debug build, slow by nature, measures nothing', () async {
    final c = await open(measures: false);
    draw(slow, windows: 4);
    expect(light(c), isFalse);
    expect(logger.events, isEmpty);
  });

  test('logs one measure with each kind of effects', () async {
    await open();
    draw(slow, windows: 2);
    draw(fast, windows: 5);

    expect(logger.events.map((e) => e['light']), [false, true]);
    expect(logger.events.first, {
      'light': false,
      'raster_ms': 30,
      'slow_frames': 100,
    });
    expect(logger.events.last['raster_ms'], 6);
  });
}

class _Logger implements StructuredLogger {
  final List<Map<String, Object?>> events = [];

  @override
  void info(
    String tag,
    Map<String, Object?> fields, {
    Object? error,
    StackTrace? stackTrace,
  }) => events.add(fields);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
