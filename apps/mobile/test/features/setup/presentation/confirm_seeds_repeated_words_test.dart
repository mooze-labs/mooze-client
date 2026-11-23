import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/selected_words_row.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/word_selection_item.dart';
import 'package:mooze_mobile/features/setup/routes.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/security/screen_security_controller.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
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

final _abandon = _phrases['12 words, "abandon" eleven times']!;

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

  /// The positions that the screen asks for, from 1.
  List<int> asked(WidgetTester tester) =>
      tester.widget<SelectedWordsRow>(find.byType(SelectedWordsRow)).positions;

  /// The words of the grid, in order.
  List<WordSelectionItem> grid(WidgetTester tester) => tester
      .widgetList<WordSelectionItem>(find.byType(WordSelectionItem))
      .toList();

  Finder free(String word) => find.byWidgetPredicate(
    (w) => w is WordSelectionItem && w.word == word && !w.isSelected,
  );

  bool confirmEnabled(WidgetTester tester) =>
      tester.widget<PrimaryButton>(find.byType(PrimaryButton)).isEnabled;

  /// Taps a word of the grid that holds [word] and is not chosen yet.
  Future<void> choose(WidgetTester tester, String word) async {
    expect(free(word), findsWidgets, reason: 'no free "$word" to choose');
    await tester.tap(free(word).first);
    await settle(tester);
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.byType(PrimaryButton));
    await settle(tester);
  }

  for (final MapEntry(key: label, value: phrase) in _phrases.entries) {
    testWidgets('the check of a phrase with $label can be completed', (
      tester,
    ) async {
      final words = phrase.split(' ');
      await open(tester, phrase);
      expect(grid(tester), hasLength(12));

      for (final position in asked(tester)) {
        await choose(tester, words[position - 1]);
      }
      expect(confirmEnabled(tester), isTrue);
      await confirm(tester);

      expect(find.text(t.setup_confirm_seed_error), findsNothing);
      expect(storage.keys[mnemonicKey], phrase);
      expect(opened.last, '/setup/pin/new');
    });
  }

  testWidgets('a 12-word phrase without repeats offers its own twelve words, '
      'as before', (tester) async {
    final phrase = _phrases['12 words without repeats']!;
    await open(tester, phrase);

    expect(
      grid(tester).map((item) => item.word),
      unorderedEquals(phrase.split(' ')),
    );
  });

  testWidgets('a word asked in several slots shows once for each of them', (
    tester,
  ) async {
    await open(tester, _abandon);
    // "about" is the twelfth word, so at least two slots ask "abandon".
    final abandons = asked(tester).where((p) => p != 12).length;
    expect(abandons, greaterThanOrEqualTo(2));

    expect(
      grid(tester).where((item) => item.word == 'abandon'),
      hasLength(abandons),
    );
  });

  testWidgets('a word fills one slot: a second tap frees it', (tester) async {
    await open(tester, _abandon);
    final slots = find.descendant(
      of: find.byType(SelectedWordsRow),
      matching: find.text('abandon'),
    );

    await tester.tap(free('abandon').first);
    await settle(tester);
    expect(slots, findsOneWidget);

    final chosen = find.byWidgetPredicate(
      (w) => w is WordSelectionItem && w.word == 'abandon' && w.isSelected,
    );
    await tester.tap(chosen);
    await settle(tester);
    expect(slots, findsNothing);
    expect(confirmEnabled(tester), isFalse);
  });

  testWidgets('a wrong word in a slot of a repeated word is refused', (
    tester,
  ) async {
    final words = _abandon.split(' ');
    await open(tester, _abandon);
    final positions = asked(tester);
    final wrong = grid(
      tester,
    ).map((item) => item.word).firstWhere((w) => !words.contains(w));

    await choose(tester, wrong);
    for (final position in positions.skip(1)) {
      await choose(tester, words[position - 1]);
    }
    expect(confirmEnabled(tester), isTrue);
    await confirm(tester);

    expect(find.text(t.setup_confirm_seed_error), findsOneWidget);
    expect(storage.keys[mnemonicKey], isNull);
    expect(opened.last, isNull);
  });

  testWidgets('the check stays the same while a route opens over it', (
    tester,
  ) async {
    final phrase = _phrases['24 words without repeats']!;
    final words = phrase.split(' ');
    await open(tester, phrase);
    final positions = asked(tester);
    final order = grid(tester).map((item) => item.word).toList();
    await choose(tester, words[positions.first - 1]);

    router.push('/setup/pin/new');
    await settle(tester);
    router.pop();
    await settle(tester);

    expect(asked(tester), positions);
    expect(grid(tester).map((item) => item.word), order);
    expect(
      find.descendant(
        of: find.byType(SelectedWordsRow),
        matching: find.text(words[positions.first - 1]),
      ),
      findsOneWidget,
    );
  });
}
