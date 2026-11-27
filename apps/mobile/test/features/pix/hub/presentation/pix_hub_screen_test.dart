import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal_record.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/providers/pix_send_providers.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/screens/pix_hub_screen.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_hub_formatters.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_primary_action_cards.dart';
import 'package:mooze_mobile/features/pix/shared/data/services/pix_onboarding_service.dart';
import 'package:mooze_mobile/features/pix/shared/di/providers/pix_onboarding_service_provider.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/first_time_pix_sheet.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_limits_info_sheet.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/glass_info_sheet.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/layout/adaptive_layout.dart';
import 'package:mooze_mobile/shared/widgets/buttons/primary_button.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// Height of the bar the shell places over the bottom of the hub.
const double _navBarHeight = 110;

/// Skips the first-access notices, which have their own tests.
class _SeenOnboarding implements PixOnboardingService {
  @override
  Future<bool> hasSeenFirstTimeDialog() async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The first access to Pix: the notices show, and an accept is recorded.
class _FirstAccess implements PixOnboardingService {
  bool marked = false;

  @override
  Future<bool> hasSeenFirstTimeDialog() async => false;

  @override
  Future<void> markFirstTimeDialogAsSeen() async => marked = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Renders the hub as the shell does: the body extends under the bar.
///
/// As in the app, the pending list waits for the status read of the pending
/// Pix sends. [onStatusRead] runs on each read.
Widget host({
  List<PixWithdrawalRecord> pending = const [],
  void Function()? onStatusRead,
  PixOnboardingService? onboarding,
}) {
  return ProviderScope(
    overrides: [
      pixOnboardingServiceProvider.overrideWithValue(
        onboarding ?? _SeenOnboarding(),
      ),
      pixPendingWithdrawalSyncProvider.overrideWith(
        (ref) async => onStatusRead?.call(),
      ),
      pixPendingWithdrawalsProvider.overrideWith((ref) {
        ref.watch(pixPendingWithdrawalSyncProvider);
        return pending;
      }),
    ],
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('pt'),
      home: Builder(
        builder: (context) => Theme(
          data: AppTheme.darkTheme(context),
          child: const Scaffold(
            extendBody: true,
            body: PixHubScreen(),
            bottomNavigationBar: SizedBox(height: _navBarHeight),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the last row ends above the navigation bar', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host());
    await tester.pump();

    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();

    final lastRow = tester.getRect(find.text('Meu nível'));
    expect(lastRow.bottom, lessThan(667 - _navBarHeight));
  });

  testWidgets('a narrow tablet keeps one column at a readable width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(768, 1024);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host());
    await tester.pump();

    final card = tester.getRect(find.byType(PixHighlightActionCard));
    expect(card.width, AdaptiveLayout.singleColumnWidth);
    expect(card.center.dx, 384);
    final operations = tester.getRect(find.text('Outras operações'));
    expect(operations.top, greaterThan(card.bottom));
  });

  testWidgets('a wide tablet puts the other operations beside the main '
      'actions', (tester) async {
    tester.view.physicalSize = const Size(1376, 1032);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host());
    await tester.pump();

    final card = tester.getRect(find.byType(PixHighlightActionCard));
    final operations = tester.getRect(find.text('Outras operações'));
    expect(operations.left, greaterThan(card.right));
    // The two columns start at the same height.
    expect(operations.top, lessThan(card.center.dy));
    expect(card.left, (1376 - AdaptiveLayout.twoColumnWidth) / 2);
  });

  testWidgets('lists the Pix sends that wait for a final status', (
    tester,
  ) async {
    final record = PixWithdrawalRecord(
      id: 'w-1',
      createdAt: DateTime.utc(2026, 10, 24, 12),
      payoutAmountInCents: 4590,
      depositAmountInCents: 4689,
      depositAmountSats: 4689000000,
      depositAddress: 'lq1qqdeposit',
      expiresAt: DateTime.utc(2026, 10, 24, 12, 30),
      maskedKey: 'a***@exemplo.com.br',
      fundingStatus: PixFundingStatus.uncertain,
    );

    await tester.pumpWidget(host(pending: [record]));
    await tester.pump();

    expect(find.text('Pix em andamento'), findsOneWidget);
    expect(
      find.text('${formatBrlCents(4590)} para a***@exemplo.com.br'),
      findsOneWidget,
    );
  });

  testWidgets('shows no section without pending Pix sends', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    expect(find.text('Pix em andamento'), findsNothing);
  });

  testWidgets('the info opens in the floating glass sheet', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    await tester.tap(find.byTooltip('Como o Pix funciona'));
    await tester.pumpAndSettle();

    expect(find.byType(GlassInfoSheet), findsOneWidget);
    expect(find.text('Aviso sobre depósitos'), findsOneWidget);
    expect(find.text('Ver taxas'), findsOneWidget);
  });

  testWidgets('a pull on the hub reads the status of the pending sends', (
    tester,
  ) async {
    var reads = 0;
    await tester.pumpWidget(host(onStatusRead: () => reads++));
    await tester.pump();
    expect(reads, 1);

    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();

    expect(reads, 2);
  });

  // The hub shows the notices on its own, so both wait the reading time.
  testWidgets('the first access shows the review notice and then the limits '
      'in floating glass sheets', (tester) async {
    final onboarding = _FirstAccess();
    await tester.pumpWidget(host(onboarding: onboarding));
    await tester.pumpAndSettle();

    PrimaryButton button() =>
        tester.widget<PrimaryButton>(find.byType(PrimaryButton).last);
    Future<void> waitReading() async {
      for (var i = 0; i < 7; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
    }

    expect(find.byType(FirstTimePixSheet), findsOneWidget);
    expect(find.byType(GlassSheet), findsOneWidget);
    expect(button().isEnabled, isFalse);

    await waitReading();
    await tester.tap(find.text('Compreendo e aceito'));
    await tester.pumpAndSettle();

    expect(onboarding.marked, isTrue);
    expect(find.byType(FirstTimePixSheet), findsNothing);
    expect(find.byType(PixLimitsInfoSheet), findsOneWidget);
    expect(button().isEnabled, isFalse);

    await waitReading();
    await tester.tap(find.text('Entendi'));
    await tester.pumpAndSettle();
    expect(find.byType(GlassSheet), findsNothing);
  });
}
