import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show loggerProvider;
import 'package:mooze_mobile/features/settings/domain/entities/visual_effects_setting.dart';
import 'package:mooze_mobile/shared/performance/frame_pace.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/themes/visual_effects.dart';

@immutable
class VisualEffectsState {
  const VisualEffectsState({required this.setting, required this.slowDevice});

  /// The choice of the user.
  final VisualEffectsSetting setting;

  /// Whether this device did not keep up with every effect.
  final bool slowDevice;

  /// Whether the app draws the light effects.
  bool get light => switch (setting) {
    VisualEffectsSetting.automatic => slowDevice,
    VisualEffectsSetting.full => false,
    VisualEffectsSetting.light => true,
  };
}

/// Whether the app measures its frames. A debug build does not: it is slow
/// on every device.
final measuresFramePaceProvider = Provider<bool>((ref) => !kDebugMode);

/// Holds the choice of the user and, while it is automatic, turns the light
/// effects on for a device that does not keep up.
///
/// The device is slow after [slowWindows] slow windows of [FramePace] in a
/// row: a single one may be a busy moment, such as the first sync. The
/// finding is kept, so the next launch starts light. It is never taken back
/// by itself: with the light effects, a good pace tells nothing of how the
/// others would run.
class VisualEffectsNotifier extends Notifier<VisualEffectsState> {
  static const settingKey = 'visualEffects';
  static const slowDeviceKey = 'visualEffectsSlowDevice';

  static const slowWindows = 2;

  FramePace _pace = FramePace();
  int _slowInARow = 0;
  bool _listening = false;

  /// The kinds of effects whose pace this launch logged.
  final Set<bool> _logged = {};

  @override
  VisualEffectsState build() {
    ref.onDispose(_stop);
    final prefs = ref.read(sharedPreferencesProvider);
    final initial = VisualEffectsState(
      setting: VisualEffectsSetting.fromStorage(prefs.getString(settingKey)),
      slowDevice: prefs.getBool(slowDeviceKey) ?? false,
    );
    _measure(initial);
    return initial;
  }

  /// Keeps the choice of the user. Automatic, chosen again, forgets what it
  /// knew of the device and measures it once more.
  Future<void> choose(VisualEffectsSetting setting) async {
    if (setting == state.setting) return;
    _set(VisualEffectsState(setting: setting, slowDevice: false));
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(settingKey, setting.storageValue);
    await prefs.remove(slowDeviceKey);
  }

  void _set(VisualEffectsState next) {
    state = next;
    _measure(next);
  }

  /// Whether the frames still tell something: the effects of [current] may
  /// prove too heavy, or their pace is not in the log yet.
  bool _isWorthMeasuring(VisualEffectsState current) =>
      (current.setting == VisualEffectsSetting.automatic && !current.light) ||
      !_logged.contains(current.light);

  /// Starts a new measure for the effects of [current], or stops.
  void _measure(VisualEffectsState current) {
    _pace = FramePace();
    _slowInARow = 0;
    if (!ref.read(measuresFramePaceProvider)) return;
    if (!_isWorthMeasuring(current)) return _stop();
    if (_listening) return;
    _listening = true;
    WidgetsBinding.instance.addTimingsCallback(_onTimings);
  }

  void _stop() {
    if (!_listening) return;
    _listening = false;
    WidgetsBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final timing in timings) {
      if (!_listening) return;
      final window = _pace.add(timing.rasterDuration);
      if (window != null) _onWindow(window);
    }
  }

  void _onWindow(FramePaceWindow window) {
    if (_logged.add(state.light)) {
      ref.read(loggerProvider).info('visual_effects.pace', {
        'light': state.light,
        'raster_ms': window.median.inMilliseconds,
        'slow_frames': (window.slowShare * 100).round(),
      });
    }
    if (!_isWorthMeasuring(state)) return _stop();
    _slowInARow = window.isSlow ? _slowInARow + 1 : 0;
    if (_slowInARow < slowWindows) return;
    _set(VisualEffectsState(setting: state.setting, slowDevice: true));
    unawaited(ref.read(sharedPreferencesProvider).setBool(slowDeviceKey, true));
  }
}

final visualEffectsProvider =
    NotifierProvider<VisualEffectsNotifier, VisualEffectsState>(
      VisualEffectsNotifier.new,
    );

/// Gives the app below the effects of [visualEffectsProvider].
class VisualEffectsHost extends ConsumerWidget {
  const VisualEffectsHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => VisualEffects(
    light: ref.watch(visualEffectsProvider.select((state) => state.light)),
    child: child,
  );
}
