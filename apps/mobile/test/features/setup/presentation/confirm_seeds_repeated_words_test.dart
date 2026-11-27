import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/setup/domain/seed_check.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_options.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_phrase.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_word_cell.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/memory_key_store.dart';
import 'setup_test_app.dart';

class _MockSession extends Mock implements SessionManagerService {}

/// The `no_screenshot` plugin talks to native over this method channel.
const _channel = MethodChannel('com.flutterplaza.no_screenshot_methods');

const _path = '/setup/create-wallet/confirm-seeds';

/// BIP39 test vectors whose phrase repeats words, and phrases without
/// repeats (SeedQR specification). All are valid BIP39 phrases.
const _phrases = {
  '12 words, "legal" "winner" "thank" twice':
      'legal winner thank year wave sausage worth useful legal winner thank '
      'yellow',
  '12 words, "abandon" eleven times':
      'abandon abandon abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon about',
  '12 words, "letter" "advice" "cage" twice':
      'letter advice cage absurd amount doctor acoustic avoid letter advice '
      'cage above',
  '12 words, "zoo" eleven times':
      'zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong',
  '24 words, "abandon" 23 times':
      'abandon abandon abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon abandon abandon abandon art',
  '24 words, eight words three times':
      'legal winner thank year wave sausage worth useful legal winner thank '
      'year wave sausage worth useful legal winner thank year wave sausage '
      'worth title',
  '24 words, "zoo" 23 times':
      'zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo '
      'zoo zoo zoo zoo zoo zoo vote',
  '12 words without repeats':
      'forum undo fragile fade shy sign arrest garment culture tube off '
      'merit',
  // Made for these tests: thirteen different words, so the grid comes from
  // the phrase alone, and half of the checks ask "abandon" twice.
  '24 words, "abandon" twelve times':
      'abandon abandon abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon legal winner thank year wave sausage '
      'worth useful letter advice cage blue',
  '24 words without repeats':
      'attack pizza motion avocado network gather crop fresh patrol '
      'unusual wild holiday candy pony ranch winter theme error hybrid van '
      'cereal salon goddess expire',
};

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late OpenedRoutes opened;
  late MemoryKeyStore storage;
  late GoRouter router;

  setUp(() {
    opened = OpenedRoutes();
    storage = MemoryKeyStore();
    SharedPreferences.setMockInitialValues({});
    // The platform applies screen protection at once.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (_) async => true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  /// Opens the verification step of [phrase] as the app routes it.
  Future<void> open(WidgetTester tester, String phrase) async {
    // In the zone of the test, whose pumps drive the plugin calls.
    ScreenSecurityController.instance.reset();
    usePhoneSize(tester);
    final session = _MockSession();
    when(
      () => session.resetIdentity(),
    ).thenAnswer((_) => TaskEither.right(unit));
    router = GoRouter(
      initialLocation: _path,
      initialExtra: phrase,
      routes: [
        setupRoutes.whereType<GoRoute>().singleWhere((r) => r.path == _path),
        opened.stub('/setup/pin/new'),
        opened.stub('/setup/create-wallet/display-seeds'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        overrides: [
          keyStoreProvider.overrideWithValue(storage),
          sessionManagerServiceProvider.overrideWithValue(session),
        ],
      ),
    );
    await settle(tester);
  }

  SeedCheckPhrase phrase(WidgetTester tester) =>
      tester.widget<SeedCheckPhrase>(find.byType(SeedCheckPhrase));

  /// The words the step on screen offers.
  List<String> offers(WidgetTester tester) =>
      tester.widget<SeedCheckOptions>(find.byType(SeedCheckOptions)).words;

  String rightWord(WidgetTester tester) =>
      phrase(tester).words[phrase(tester).blank! - 1];

  Future<void> pick(WidgetTester tester, String word) async {
    await tester.tap(
      find.descendant(
        of: find.byType(SeedCheckOptions),
        matching: find.text(word),
      ),
    );
    await settle(tester);
  }

  for (final MapEntry(key: label, value: phrase) in _phrases.entries) {
    testWidgets('the check of a phrase with $label can be completed, each '
        'word offered once, with no other word on screen', (tester) async {
      final words = phrase.split(' ');
      await open(tester, phrase);
      var steps = 0;

      while (find.byType(SeedCheckOptions).evaluate().isNotEmpty) {
        final right = rightWord(tester);
        final offered = offers(tester);
        final onScreen = {
          for (final cell in tester.widgetList<SeedWordCell>(
            find.byType(SeedWordCell),
          ))
            if (cell.word != null) cell.word!,
        };
        expect(offered, hasLength(SeedCheck.offered));
        expect(offered.toSet(), hasLength(SeedCheck.offered));
        expect(offered.where((w) => w == right), hasLength(1));
        expect(
          offered.where((w) => w != right && onScreen.contains(w)),
          isEmpty,
        );
        await pick(tester, right);
        steps++;
      }

      expect(steps, words.length ~/ SeedCheck.group);
      expect(storage.keys[mnemonicKey], phrase);
      expect(opened.last, '/setup/pin/new');
    });
  }

  testWidgets('a wrong word in a slot of a repeated word saves nothing', (
    tester,
  ) async {
    await open(tester, _phrases['12 words, "abandon" eleven times']!);
    final right = rightWord(tester);

    await pick(tester, offers(tester).firstWhere((w) => w != right));
    await settle(tester);

    expect(storage.keys[mnemonicKey], isNull);
    // Opened on its own, the check opens the phrase instead of the PIN.
    expect(opened.locations, ['/setup/create-wallet/display-seeds']);
  });

  testWidgets('the check stays the same while a route opens over it', (
    tester,
  ) async {
    await open(tester, _phrases['24 words without repeats']!);
    await pick(tester, rightWord(tester));
    final blank = phrase(tester).blank;
    final order = offers(tester);

    router.push('/setup/pin/new');
    await settle(tester);
    router.pop();
    await settle(tester);

    expect(phrase(tester).blank, blank);
    expect(offers(tester), order);
    expect(find.text(t.setup_confirm_seed_step(2, 6)), findsOneWidget);
  });
}
