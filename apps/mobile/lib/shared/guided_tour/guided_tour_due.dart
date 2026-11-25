import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

/// The names of the guided tours that another screen asks for.
abstract final class GuidedTourIds {
  /// The tour of the home, asked for when a wallet is created or imported.
  static const home = 'home';
}

/// Whether the guided tour named by the argument waits for its screen, on
/// this device. Unlike [guidedTourSeenProvider], which lets a tour start
/// on the first visit, this lets it start only after something asked for
/// it: the tour of the home shows after a new wallet, not to every user.
final guidedTourDueProvider =
    NotifierProvider.family<GuidedTourDue, bool, String>(GuidedTourDue.new);

/// The mark of one tour that waits. It lives in the preferences, so a tour
/// asked for still waits if the app closes before its screen shows.
class GuidedTourDue extends FamilyNotifier<bool, String> {
  /// The start of the preferences key of every tour.
  static const prefsPrefix = 'guided_tour_due.';

  /// The preferences key of the tour [id].
  static String prefsKeyOf(String id) => '$prefsPrefix$id';

  @override
  bool build(String id) =>
      ref.read(sharedPreferencesProvider).getBool(prefsKeyOf(id)) ?? false;

  /// The tour should show the next time its screen is ready.
  Future<void> ask() async {
    state = true;
    await ref.read(sharedPreferencesProvider).setBool(prefsKeyOf(arg), true);
  }

  /// The tour showed, or no longer applies.
  Future<void> clear() async {
    state = false;
    await ref.read(sharedPreferencesProvider).remove(prefsKeyOf(arg));
  }
}
