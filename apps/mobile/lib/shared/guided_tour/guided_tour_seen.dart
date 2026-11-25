import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';

/// Whether the user saw the guided tour named by the argument, on this
/// device. A tour starts by itself only while this is false.
final guidedTourSeenProvider =
    NotifierProvider.family<GuidedTourSeen, bool, String>(GuidedTourSeen.new);

/// The mark of one guided tour. It lives in the preferences, like the other
/// choices of the device, so a reinstall shows the tours again.
class GuidedTourSeen extends FamilyNotifier<bool, String> {
  /// The start of the preferences key of every tour.
  static const prefsPrefix = 'guided_tour_seen.';

  /// The preferences key of the tour [id].
  static String prefsKeyOf(String id) => '$prefsPrefix$id';

  @override
  bool build(String id) =>
      ref.read(sharedPreferencesProvider).getBool(prefsKeyOf(id)) ?? false;

  /// The user ended the tour, by its last step or by skipping it.
  Future<void> markSeen() async {
    state = true;
    await ref.read(sharedPreferencesProvider).setBool(prefsKeyOf(arg), true);
  }
}
