import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/guided_tour/guided_tour_due.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether a guided tour waits for its screen, as the tour of the home
/// after a new wallet: set when the wallet is created or imported, on this
/// device.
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

  test('no tour waits until one is asked for', () async {
    final c = await container();
    expect(c.read(guidedTourDueProvider('home')), isFalse);
  });

  test('a tour asked for waits in the next launch too, and alone', () async {
    final c = await container();
    await c.read(guidedTourDueProvider('home').notifier).ask();
    expect(c.read(guidedTourDueProvider('home')), isTrue);
    expect(c.read(guidedTourDueProvider('swap')), isFalse);

    final prefs = await SharedPreferences.getInstance();
    final next = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(next.dispose);
    expect(next.read(guidedTourDueProvider('home')), isTrue);
  });

  test('a tour shown no longer waits', () async {
    final c = await container({GuidedTourDue.prefsKeyOf('home'): true});
    await c.read(guidedTourDueProvider('home').notifier).clear();
    expect(c.read(guidedTourDueProvider('home')), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(GuidedTourDue.prefsKeyOf('home')), isNull);
  });
}
