import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/setup/domain/seed_check.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/confirm_seeds.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_options.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_check_phrase.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_word_cell.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/memory_key_store.dart';
import 'setup_test_app.dart';

class _MockSession extends Mock implements SessionManagerService {}

/// Twelve different words, so each word has one position.
const _words = [
  'abacate',
  'banana',
  'caju',
  'damasco',
  'figo',
  'goiaba',
  'jaca',
  'kiwi',
  'limão',
  'manga',
  'nêspera',
  'pera',
];

/// A valid 24-word phrase without repeats (SeedQR specification).
const _phrase24 =
    'attack pizza motion avocado network gather crop fresh patrol unusual '
    'wild holiday candy pony ranch winter theme error hybrid van cereal '
    'salon goddess expire';

const _phrasePath = '/setup/create-wallet/display-seeds';
const _checkPath = '/setup/create-wallet/confirm-seeds';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));
  late OpenedRoutes opened;
  late MemoryKeyStore storage;

  /// What the check popped with, back on the phrase.
  late List<Object?> results;

  setUp(() {
    opened = OpenedRoutes();
    storage = MemoryKeyStore();
    results = [];
    SharedPreferences.setMockInitialValues({});
  });

  /// Opens the check of [phrase] over a stand-in for the phrase screen,
  /// which records what the check pops with.
  Future<void> open(
    WidgetTester tester, {
    String phrase = '',
    double textScale = 1,
    bool reduceMotion = false,
    bool smallPhone = false,
    List<Override> overrides = const [],
  }) async {
    usePhoneSize(tester);
    if (smallPhone) {
      // 320 × 568 pt, the smallest phone the app runs on.
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2;
    }
    final session = _MockSession();
    when(
      () => session.resetIdentity(),
    ).thenAnswer((_) => TaskEither.right(unit));
    final router = GoRouter(
      initialLocation: _phrasePath,
      routes: [
        GoRoute(
          path: _phrasePath,
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(
                await context.push<SeedCheckMiss>(
                  _checkPath,
                  extra: phrase.isEmpty ? _words.join(' ') : phrase,
                ),
              ),
              child: const Text('check'),
            ),
          ),
        ),
        GoRoute(
          path: _checkPath,
          builder: (_, _) => const ConfirmMnemonicScreen(),
        ),
        opened.stub('/setup/pin/new'),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      setupTestApp(
        router: router,
        textScale: textScale,
        reduceMotion: reduceMotion,
        overrides: [
          keyStoreProvider.overrideWithValue(storage),
          sessionManagerServiceProvider.overrideWithValue(session),
          ...overrides,
        ],
      ),
    );
    await settle(tester);
    await tester.tap(find.text('check'));
    await settle(tester);
  }

  SeedCheckPhrase phrase(WidgetTester tester) =>
      tester.widget<SeedCheckPhrase>(find.byType(SeedCheckPhrase));

  /// The words the step on screen offers.
  List<String> offers(WidgetTester tester) =>
      tester.widget<SeedCheckOptions>(find.byType(SeedCheckOptions)).words;

  /// The asked position on screen, from 1.
  int blank(WidgetTester tester) => phrase(tester).blank!;

  String rightWord(WidgetTester tester) =>
      phrase(tester).words[blank(tester) - 1];

  String wrongWord(WidgetTester tester) =>
      offers(tester).firstWhere((w) => w != rightWord(tester));

  /// Taps [word] among the offers, without waiting for the answer.
  Future<void> tapOffer(WidgetTester tester, String word) => tester.tap(
    find.descendant(
      of: find.byType(SeedCheckOptions),
      matching: find.text(word),
    ),
  );

  Future<void> pick(WidgetTester tester, String word) async {
    await tapOffer(tester, word);
    await settle(tester);
  }

  /// Picks a wrong word and waits until the check has left.
  Future<void> pickWrong(WidgetTester tester) async {
    await pick(tester, wrongWord(tester));
    await settle(tester);
  }

  /// The row of the word at [number] on screen, holding [word], or blank
  /// for null.
  Finder row(int number, String? word) => find.descendant(
    of: find.byType(SeedCheckPhrase),
    matching: find.byWidgetPredicate(
      (w) => w is SeedWordCell && w.number == number && w.word == word,
    ),
  );

  /// The numbers of the words on screen.
  List<int> shown(WidgetTester tester) => [
    for (final cell in tester.widgetList<SeedWordCell>(
      find.descendant(
        of: find.byType(SeedCheckPhrase),
        matching: find.byType(SeedWordCell),
      ),
    ))
      cell.number,
  ];

  testWidgets('walks the phrase four words at a time, each group with one '
      'word blank', (tester) async {
    await open(tester);
    final asked = <int>[];

    for (var step = 0; step < 3; step++) {
      expect(find.text(t.setup_confirm_seed_step(step + 1, 3)), findsOneWidget);
      final group = [for (var n = step * 4 + 1; n <= step * 4 + 4; n++) n];
      expect(shown(tester), group, reason: 'step $step');
      final position = blank(tester);
      expect(group, contains(position));
      expect(
        find.text(
          '${t.setup_confirm_seed_question}'
          '${t.setup_confirm_seed_question_position(position)}',
          findRichText: true,
        ),
        findsOneWidget,
      );
      for (final n in group) {
        expect(
          row(n, n == position ? null : _words[n - 1]),
          findsOneWidget,
          reason: 'word $n at step $step',
        );
      }
      // The blank keeps its word off the screen.
      expect(
        find.descendant(
          of: find.byType(SeedCheckPhrase),
          matching: find.text(_words[position - 1]),
        ),
        findsNothing,
      );
      asked.add(position);
      await pick(tester, rightWord(tester));
    }

    expect(asked, hasLength(3));
    expect(opened.locations, ['/setup/pin/new']);
  });

  testWidgets('each step offers its word once, among words of the phrase '
      'that are not on screen', (tester) async {
    await open(tester);

    for (var step = 0; step < 3; step++) {
      final words = offers(tester);
      final right = rightWord(tester);
      final onScreen = [for (final n in shown(tester)) _words[n - 1]];
      expect(words, hasLength(SeedCheck.offered));
      expect(words.where((w) => w == right), hasLength(1));
      final others = words.where((w) => w != right);
      expect(_words, containsAll(others));
      expect(others.where(onScreen.contains), isEmpty);
      await pick(tester, right);
    }
  });

  testWidgets('a right word fills the blank before the next step', (
    tester,
  ) async {
    await open(tester);
    final position = blank(tester);
    final word = rightWord(tester);

    await tapOffer(tester, word);
    await tester.pump();
    // Long enough for the fill to show, short of the pause after it.
    await tester.pump(const Duration(milliseconds: 300));

    expect(row(position, word), findsOneWidget);
    expect(phrase(tester).pickedRight, isTrue);
    expect(find.text(t.setup_confirm_seed_step(1, 3)), findsOneWidget);

    await settle(tester);
    expect(blank(tester), isNot(position));
    expect(find.text(t.setup_confirm_seed_step(2, 3)), findsOneWidget);
  });

  testWidgets('the last right word saves the new phrase, makes every cache '
      'of the old one read again, and opens the first PIN', (tester) async {
    storage.keys[mnemonicKey] = 'an old wallet';
    await open(tester);
    final providers = ProviderScope.containerOf(
      tester.element(find.byType(ConfirmMnemonicScreen)),
    );

    for (var step = 0; step < 3; step++) {
      expect(storage.keys[mnemonicKey], 'an old wallet');
      await pick(tester, rightWord(tester));
    }

    expect(storage.keys[mnemonicKey], _words.join(' '));
    expect(providers.read(walletEpochProvider), 1);
    expect(opened.locations, ['/setup/pin/new']);
  });

  for (final step in [0, 2]) {
    testWidgets('a wrong word at step ${step + 1} goes back to the phrase '
        'with its position, and saves nothing', (tester) async {
      await open(tester);
      for (var i = 0; i < step; i++) {
        await pick(tester, rightWord(tester));
      }
      final position = blank(tester);

      await pickWrong(tester);

      expect(find.byType(ConfirmMnemonicScreen), findsNothing);
      expect(results, hasLength(1));
      expect(results.single, isA<SeedCheckMiss>());
      expect((results.single! as SeedCheckMiss).position, position);
      expect(storage.keys[mnemonicKey], isNull);
      expect(opened.locations, isEmpty);
    });
  }

  testWidgets('a wrong word shows as wrong before the way back', (
    tester,
  ) async {
    await open(tester);
    final position = blank(tester);
    final wrong = wrongWord(tester);

    await tapOffer(tester, wrong);
    await tester.pump();
    // Long enough for the shake to end, short of the pause after it.
    await tester.pump(const Duration(milliseconds: 400));

    expect(row(position, wrong), findsOneWidget);
    expect(phrase(tester).pickedRight, isFalse);
    expect(find.byIcon(Icons.close_rounded), findsWidgets);
    expect(results, isEmpty);

    await settle(tester);
    await settle(tester);
    expect(results, hasLength(1));
  });

  testWidgets('no other word takes a tap while an answer shows', (
    tester,
  ) async {
    await open(tester);
    final wrong = wrongWord(tester);
    final right = rightWord(tester);

    await tapOffer(tester, right);
    await tester.pump();
    await tapOffer(tester, wrong);
    await settle(tester);

    expect(results, isEmpty);
    expect(find.text(t.setup_confirm_seed_step(2, 3)), findsOneWidget);
  });

  testWidgets('the back button leaves the check without a miss', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.byType(BackButton));
    await settle(tester);

    expect(find.byType(ConfirmMnemonicScreen), findsNothing);
    expect(results, [null]);
  });

  testWidgets('sits on the screen backdrop, with the phrase and the words '
      'on glass', (tester) async {
    await open(tester);

    expect(find.byType(AppBackdrop), findsWidgets);
    for (final part in [SeedCheckPhrase, SeedCheckOptions]) {
      expect(
        find.descendant(
          of: find.byType(GlassPanel),
          matching: find.byType(part),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('a 24-word phrase takes six steps; on a small phone at 200% '
      'text each blank scrolls into view above the words to pick', (
    tester,
  ) async {
    await open(tester, phrase: _phrase24, textScale: 2, smallPhone: true);
    expect(tester.takeException(), isNull);

    for (var step = 0; step < 6; step++) {
      expect(find.text(t.setup_confirm_seed_step(step + 1, 6)), findsOneWidget);
      final cell = find.descendant(
        of: find.byType(SeedCheckPhrase),
        matching: find.bySemanticsLabel(
          t.setup_confirm_seed_blank(blank(tester)),
        ),
      );
      final options = tester.getRect(find.byType(SeedCheckOptions));
      final rect = tester.getRect(cell);
      expect(rect.bottom, lessThanOrEqualTo(options.top), reason: 'step $step');
      expect(rect.top, greaterThanOrEqualTo(0), reason: 'step $step');
      await pick(tester, rightWord(tester));
    }
    expect(opened.locations, ['/setup/pin/new']);
  });

  testWidgets('works with reduced motion', (tester) async {
    await open(tester, reduceMotion: true);

    await pick(tester, rightWord(tester));
    expect(find.text(t.setup_confirm_seed_step(2, 3)), findsOneWidget);
    final position = blank(tester);
    await pickWrong(tester);

    expect(tester.takeException(), isNull);
    expect((results.single! as SeedCheckMiss).position, position);
  });
}
