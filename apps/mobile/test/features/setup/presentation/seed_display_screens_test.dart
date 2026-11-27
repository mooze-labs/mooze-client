import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/features/settings/presentation/screens/view_mnemonic.dart';
import 'package:mooze_mobile/features/setup/domain/seed_qr.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/confirm_seeds.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/display_seeds.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_display.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/create_wallet/widgets/seed_word_cell.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/app_backdrop.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';

import 'setup_test_app.dart';

const _mnemonic =
    'abacate banana caju damasco figo goiaba jaca kiwi limão manga nêspera '
    'uva';

/// Vector 4 of the SeedQR specification, a valid BIP39 phrase.
const _bip39 =
    'forum undo fragile fade shy sign arrest garment culture tube off merit';

const _qrSubtitle =
    'Escaneie com o app da carteira de destino para importar sua frase.';

const _qrWarning =
    'Quem tiver este código tem acesso aos seus fundos. Não compartilhe nem '
    'tire foto.';

void main() {
  late OpenedRoutes opened;

  setUp(() => opened = OpenedRoutes());

  Future<void> open(
    WidgetTester tester,
    String path, {
    double textScale = 1,
    String mnemonic = _mnemonic,
  }) async {
    usePhoneSize(tester);
    final router = GoRouter(
      initialLocation: path,
      routes: [
        GoRoute(
          path: '/setup/create-wallet/display-seeds',
          builder: (_, _) => DisplaySeedsScreen(mnemonic: mnemonic),
        ),
        GoRoute(
          path: '/settings/seed',
          builder: (_, _) => ViewMnemonicScreen(mnemonic: mnemonic),
        ),
        opened.stub('/setup/create-wallet/confirm-seeds'),
      ],
    );
    await tester.pumpWidget(setupTestApp(router: router, textScale: textScale));
    await settle(tester);
  }

  Future<void> reveal(WidgetTester tester) async {
    await tester.tap(find.text('Toque para revelar'));
    await settle(tester);
  }

  void expectWordsOnGlass([String mnemonic = _mnemonic]) {
    final grid = find.descendant(
      of: find.byType(GlassPanel),
      matching: find.byType(MnemonicGridDisplay),
    );
    expect(grid, findsOneWidget);
    final fades = find.ancestor(
      of: grid,
      matching: find.byType(FadeTransition),
    );
    for (final fade in fades.evaluate()) {
      expect((fade.widget as FadeTransition).opacity.value, 1);
    }
    for (final word in mnemonic.split(' ')) {
      expect(
        find.descendant(
          of: grid,
          matching: find.textContaining(word, findRichText: true),
        ),
        findsOneWidget,
      );
    }
  }

  void expectNoWord() {
    for (final word in _mnemonic.split(' ')) {
      expect(find.textContaining(word, findRichText: true), findsNothing);
    }
  }

  for (final (name, path) in [
    ('the new phrase', '/setup/create-wallet/display-seeds'),
    ('the phrase in the settings', '/settings/seed'),
  ]) {
    group(name, () {
      testWidgets('hides the words under glass until the user reveals them', (
        tester,
      ) async {
        await open(tester, path);

        expect(find.byType(AppBackdrop), findsWidgets);
        expectNoWord();

        await reveal(tester);

        expectWordsOnGlass();
        expect(find.text('Toque para revelar'), findsNothing);
      });

      testWidgets('keeps the words from screen readers while hidden', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await open(tester, path);

        for (final word in _mnemonic.split(' ')) {
          expect(find.bySemanticsLabel(RegExp(word)), findsNothing);
        }
        expect(find.bySemanticsLabel('Toque para revelar'), findsOneWidget);
        semantics.dispose();
      });

      testWidgets('a tap on the words blurs them again', (tester) async {
        await open(tester, path);
        await reveal(tester);

        await tester.tap(find.byType(MnemonicGridDisplay));
        await settle(tester);

        expectNoWord();
        expect(find.text('Toque para revelar'), findsOneWidget);
      });

      testWidgets('hides the words when the app leaves the foreground', (
        tester,
      ) async {
        await open(tester, path);
        await reveal(tester);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expectNoWord();

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expectNoWord();
      });

      testWidgets('fits a phone at 200% text', (tester) async {
        await open(tester, path, textScale: 2);
        await reveal(tester);

        expect(tester.takeException(), isNull);
      });
    });
  }

  testWidgets('the new phrase goes on to its confirmation', (tester) async {
    await open(tester, '/setup/create-wallet/display-seeds');

    await tester.tap(find.text('Confirmar frase'));
    await settle(tester);

    expect(opened.last, '/setup/create-wallet/confirm-seeds');
    expect(opened.extras.last, _mnemonic);
  });

  testWidgets('the new phrase has no QR code', (tester) async {
    await open(tester, '/setup/create-wallet/display-seeds');

    expect(find.text('QR code'), findsNothing);
    expect(find.byType(PixQrPanel), findsNothing);
  });

  testWidgets('the settings offer no way to copy the phrase', (tester) async {
    // The system clipboard is readable by other apps and, on iOS, synced to
    // other devices: the phrase must never reach it from the app.
    final clipboardWrites = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardWrites.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await open(tester, '/settings/seed');
    await reveal(tester);

    expect(find.text('Copiar seed'), findsNothing);
    expect(find.text('Copiado'), findsNothing);
    expect(find.byTooltip('Copiar seed'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('cop', caseSensitive: false)), findsNothing);
    expect(clipboardWrites, isEmpty);
  });

  testWidgets('the settings show the phrase as a QR code that the import '
      'reads back', (tester) async {
    await open(tester, '/settings/seed', mnemonic: _bip39);

    await tester.tap(find.text('QR code'));
    await settle(tester);

    expect(find.byType(PixQrPanel), findsNothing);
    final drawnCodes = [
      for (final code
          in find
              .byWidgetPredicate(
                (w) => w.runtimeType.toString() == 'PrettyQrDataView',
              )
              .evaluate())
        (code.widget as dynamic).data as String,
    ];
    expect(drawnCodes, isNotEmpty);
    expect(drawnCodes, isNot(contains(_bip39)));
    expect(
      find.textContaining('QR code de Recuperação', findRichText: true),
      findsOneWidget,
    );
    expect(find.text(_qrSubtitle), findsOneWidget);
    expect(find.text(_qrWarning), findsOneWidget);

    await reveal(tester);

    final phraseQr = find.byWidgetPredicate(
      (w) => w is PixQrPanel && w.data == _bip39,
    );
    expect(phraseQr, findsOneWidget);
    expect(
      find.ancestor(of: phraseQr, matching: find.byType(GlassPanel)),
      findsNothing,
    );
    final qr = tester.widget<PixQrPanel>(phraseQr);
    expect(SeedQr.decode(text: qr.data), right(_bip39));

    await tester.tap(phraseQr);
    await settle(tester);
    expect(phraseQr, findsNothing);

    await reveal(tester);
    await tester.tap(find.text('Palavras'));
    await settle(tester);
    expectWordsOnGlass(_bip39);
    expect(
      find.textContaining('Palavras de Recuperação', findRichText: true),
      findsOneWidget,
    );
    expect(find.text(_qrWarning), findsNothing);
  });

  testWidgets('the QR code of the phrase fits a phone at 200% text', (
    tester,
  ) async {
    await open(tester, '/settings/seed', textScale: 2);

    await tester.tap(find.text('QR code'));
    await settle(tester);
    await reveal(tester);

    expect(tester.takeException(), isNull);
  });

  group('back from a confirmation', () {
    final t = lookupAppLocalizations(const Locale('pt'));

    /// Opens the new phrase over a confirmation that pops with what the
    /// test taps: a miss of word 7, or nothing.
    Future<void> openOverCheck(
      WidgetTester tester, {
      double textScale = 1,
    }) async {
      usePhoneSize(tester);
      final router = GoRouter(
        initialLocation: '/setup/create-wallet/display-seeds',
        routes: [
          GoRoute(
            path: '/setup/create-wallet/display-seeds',
            builder: (_, _) => const DisplaySeedsScreen(mnemonic: _mnemonic),
          ),
          GoRoute(
            path: '/setup/create-wallet/confirm-seeds',
            builder: (context, _) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () => context.pop(const SeedCheckMiss(7)),
                    child: const Text('miss'),
                  ),
                  TextButton(
                    onPressed: () => context.pop(),
                    child: const Text('back'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        setupTestApp(router: router, textScale: textScale),
      );
      await settle(tester);
    }

    Future<void> check(WidgetTester tester, String outcome) async {
      await tester.tap(find.text('Confirmar frase'));
      await settle(tester);
      await tester.tap(find.text(outcome));
      await settle(tester);
    }

    /// The numbers of the words marked to look at.
    List<int> marked(WidgetTester tester) => [
      for (final cell in tester.widgetList<SeedWordCell>(
        find.byType(SeedWordCell),
      ))
        if (cell.tone == SeedWordTone.focus) cell.number,
    ];

    testWidgets('a wrong word names its position, and the phrase marks it', (
      tester,
    ) async {
      await openOverCheck(tester);

      await check(tester, 'miss');

      expect(find.text(t.setup_confirm_seed_missed(7)), findsOneWidget);
      // Marked while hidden too, so the user knows where to look.
      expect(marked(tester), [7]);
      await reveal(tester);
      expect(marked(tester), [7]);
      expect(
        find.textContaining('7. jaca', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a way back without a miss clears the last one', (
      tester,
    ) async {
      await openOverCheck(tester);
      await check(tester, 'miss');

      await check(tester, 'back');

      expect(find.text(t.setup_confirm_seed_missed(7)), findsNothing);
      expect(marked(tester), isEmpty);
    });

    testWidgets('the note fits a phone at 200% text', (tester) async {
      await openOverCheck(tester, textScale: 2);

      await check(tester, 'miss');
      await reveal(tester);

      expect(find.text(t.setup_confirm_seed_missed(7)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
