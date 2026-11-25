import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour_seen.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the user saw a guided tour, by tour, on this device.
void main() {
  Future<ProviderContainer> container([
    Map<String, Object> stored = const {},
  ]) async {
    SharedPreferences.setMockInitialValues(stored);
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('a tour never seen is not seen', () async {
    final c = await container();
    expect(c.read(guidedTourSeenProvider('swap')), isFalse);
  });

  test('a tour marked seen stays seen in the next launch', () async {
    final c = await container();
    await c.read(guidedTourSeenProvider('swap').notifier).markSeen();
    expect(c.read(guidedTourSeenProvider('swap')), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(GuidedTourSeen.prefsKeyOf('swap')), isTrue);
    final next = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(next.dispose);
    expect(next.read(guidedTourSeenProvider('swap')), isTrue);
  });

  test('each tour keeps its own mark', () async {
    final c = await container({GuidedTourSeen.prefsKeyOf('pix'): true});
    expect(c.read(guidedTourSeenProvider('pix')), isTrue);
    expect(c.read(guidedTourSeenProvider('swap')), isFalse);
  });
}
