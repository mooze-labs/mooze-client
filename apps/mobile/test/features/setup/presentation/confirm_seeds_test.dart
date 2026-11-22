import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/confirm_seeds.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/selected_words_row.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/word_grid_selector.dart';
import 'package:mooze_mobile/shared/authentication/providers/session_manager_service_provider.dart';
import 'package:mooze_mobile/shared/authentication/services/session_manager_service.dart';
import 'package:mooze_mobile/shared/key_management/providers/key_store_provider.dart';
import 'package:mooze_mobile/shared/key_management/providers/wallet_epoch_provider.dart';
import 'package:mooze_mobile/shared/key_management/store/key_store.dart';
import 'package:mooze_mobile/shared/key_management/store/mnemonic_store_impl.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'setup_test_app.dart';

class _MockSession extends Mock implements SessionManagerService {}

/// Secure storage, in memory.
class _MemoryKeyStore implements KeyStore {
  final keys = <String, String>{};

  @override
  TaskEither<String, Option<String>> getKey(String key) =>
      TaskEither.right(Option.fromNullable(keys[key]));

  @override
  TaskEither<String, Unit> saveKey(String key, String value) {
    keys[key] = value;
    return TaskEither.right(unit);
  }

  @override
  TaskEither<String, Unit> deleteKey(String key) {
    keys.remove(key);
    return TaskEither.right(unit);
  }
}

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

void main() {
  late OpenedRoutes opened;

  setUp(() => opened = OpenedRoutes());

  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    List<Override> overrides = const [],
  }) async {
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: '/setup/create-wallet/confirm-seeds',
      initialExtra: _words.join(' '),
      routes: [
        GoRoute(
          path: '/setup/create-wallet/confirm-seeds',
          builder: (_, _) => const ConfirmMnemonicScreen(),
        ),
        opened.stub('/setup/pin/new'),
      ],
    );
    await tester.pumpWidget(
      setupTestApp(router: router, textScale: textScale, overrides: overrides),
    );
    await settle(tester);
  }

  /// The positions that the screen asks for, from 1.
  List<int> asked(WidgetTester tester) =>
      tester.widget<SelectedWordsRow>(find.byType(SelectedWordsRow)).positions;

  bool confirmEnabled(WidgetTester tester) =>
      tester.widget<PrimaryButton>(find.byType(PrimaryButton)).isEnabled;

  Future<void> choose(WidgetTester tester, String word) async {
    await tester.tap(
      find.descendant(
        of: find.byType(WordSelectionGrid),
        matching: find.text(word),
      ),
    );
    await settle(tester);
  }

  testWidgets('confirm waits for the three words', (tester) async {
    await open(tester);
    final positions = asked(tester);
    expect(confirmEnabled(tester), isFalse);

    await choose(tester, _words[positions[0] - 1]);
    await choose(tester, _words[positions[1] - 1]);
    expect(confirmEnabled(tester), isFalse);
    await choose(tester, _words[positions[2] - 1]);

    expect(confirmEnabled(tester), isTrue);
  });

  testWidgets('confirming saves the new phrase, makes every cache of the '
      'old one read again, and opens the first PIN', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = _MemoryKeyStore()..keys[mnemonicKey] = 'an old wallet';
    final session = _MockSession();
    when(
      () => session.resetIdentity(),
    ).thenAnswer((_) => TaskEither.right(unit));
    await open(
      tester,
      overrides: [
        keyStoreProvider.overrideWithValue(storage),
        sessionManagerServiceProvider.overrideWithValue(session),
      ],
    );
    final providers = ProviderScope.containerOf(
      tester.element(find.byType(ConfirmMnemonicScreen)),
    );
    final positions = asked(tester);
    for (final position in positions) {
      await choose(tester, _words[position - 1]);
    }

    await tester.tap(find.byType(PrimaryButton));
    await settle(tester);

    expect(storage.keys[mnemonicKey], _words.join(' '));
    expect(providers.read(walletEpochProvider), 1);
    expect(opened.last, '/setup/pin/new');
  });

  testWidgets('a second tap frees the slot of a word', (tester) async {
    await open(tester);
    final word = _words[asked(tester)[0] - 1];

    await choose(tester, word);
    expect(
      find.descendant(
        of: find.byType(SelectedWordsRow),
        matching: find.text(word),
      ),
      findsOneWidget,
    );

    await choose(tester, word);
    expect(
      find.descendant(
        of: find.byType(SelectedWordsRow),
        matching: find.text(word),
      ),
      findsNothing,
    );
  });

  testWidgets('words in the wrong order show the error', (tester) async {
    await open(tester);
    final positions = asked(tester);
    for (final position in positions.reversed) {
      await choose(tester, _words[position - 1]);
    }

    await tester.tap(find.text('Confirmar'));
    await settle(tester);

    expect(
      find.text('Uma ou mais palavras estão incorretas. Tente novamente.'),
      findsOneWidget,
    );
  });

  testWidgets('sits on the screen backdrop, with the words on glass', (
    tester,
  ) async {
    await open(tester);

    expect(find.byType(AppBackdrop), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(GlassPanel),
        matching: find.byType(WordSelectionGrid),
      ),
      findsOneWidget,
    );
  });

  testWidgets('fits a phone at 200% text', (tester) async {
    await open(tester, textScale: 2);

    expect(tester.takeException(), isNull);
  });
}
