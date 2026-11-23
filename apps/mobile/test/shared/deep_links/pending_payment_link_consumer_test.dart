import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_mobile/app/session/session_lock_controller.dart';
import 'package:mooze_mobile/app/session/session_lock_state.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/clean_address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/deep_links/payment_link_channel.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link_consumer.dart';

const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _bip21 = 'bitcoin:$_address?amount=0.001';

/// The form check reads balances; these tests only look at the form state.
class _NoValidation extends SendValidationController {
  _NoValidation(super.ref);

  @override
  Future<void> validateTransaction() async {}
}

/// A session lock that starts in [initial].
class _Lock extends SessionLockController {
  _Lock(this.initial);

  final SessionLockState initial;

  @override
  SessionLockState build() => initial;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = PaymentLinkChannel.channel;
  String? launchLink;

  setUp(() async {
    launchLink = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'getInitialLink' ? launchLink : null;
    });
  });

  tearDown(() {
    PendingPaymentLink.take();
    PaymentLinkChannel.uninstall();
    messenger.setMockMethodCallHandler(channel, null);
  });

  /// What the native side sends when a link opens the running app.
  Future<void> platformSends(WidgetTester tester, String raw) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('onLink', raw)),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  /// Home holds the consumer; the send screen is a stand-in.
  Future<ProviderContainer> pumpApp(
    WidgetTester tester, {
    required SessionLockState lock,
  }) async {
    await PaymentLinkChannel.install();
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(
          path: '/home',
          builder: (_, _) => const PendingPaymentLinkConsumer(
            child: Scaffold(body: Text('home')),
          ),
        ),
        GoRoute(
          path: '/send-asset',
          builder: (_, _) => const Scaffold(body: Text('send')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionLockControllerProvider.overrideWith(() => _Lock(lock)),
          sendValidationControllerProvider.overrideWith(_NoValidation.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(Navigator)));
  }

  testWidgets('a link opens the send flow prefilled when unlocked', (
    tester,
  ) async {
    final container = await pumpApp(tester, lock: SessionLockState.unlocked);
    expect(find.text('home'), findsOneWidget);

    await platformSends(tester, _bip21);

    expect(find.text('send'), findsOneWidget);
    expect(container.read(addressStateProvider), contains(_address));
    expect(PendingPaymentLink.value.value, isNull, reason: 'consumed once');
  });

  testWidgets('a link waits while locked and opens after unlock', (
    tester,
  ) async {
    final container = await pumpApp(tester, lock: SessionLockState.locked);

    await platformSends(tester, _bip21);

    expect(find.text('home'), findsOneWidget, reason: 'nothing under the lock');
    expect(container.read(addressStateProvider), isEmpty);
    expect(PendingPaymentLink.value.value, _bip21, reason: 'still pending');

    container.read(sessionLockControllerProvider.notifier).unlock();
    await tester.pumpAndSettle();

    expect(find.text('send'), findsOneWidget);
    expect(container.read(addressStateProvider), contains(_address));
  });

  testWidgets('the launch link opens once home is reached unlocked', (
    tester,
  ) async {
    launchLink = _bip21;
    final container = await pumpApp(tester, lock: SessionLockState.unlocked);

    expect(find.text('send'), findsOneWidget);
    expect(container.read(addressStateProvider), contains(_address));
  });

  testWidgets('a link in uppercase pays the lowercase address', (tester) async {
    final container = await pumpApp(tester, lock: SessionLockState.unlocked);

    await platformSends(tester, _bip21.toUpperCase());

    expect(find.text('send'), findsOneWidget);
    expect(container.read(addressStateProvider), _bip21);
    expect(container.read(cleanAddressProvider), _address);
    expect(container.read(finalAmountProvider), 100000);
  });

  testWidgets('a link whose address is in mixed case stays on home', (
    tester,
  ) async {
    final container = await pumpApp(tester, lock: SessionLockState.unlocked);

    await platformSends(tester, 'BITCOIN:BC1Q${_address.substring(4)}');

    expect(find.text('home'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(container.read(addressStateProvider), isEmpty);
  });

  testWidgets('a link that is not a valid payment stays on home', (
    tester,
  ) async {
    final container = await pumpApp(tester, lock: SessionLockState.unlocked);

    // The form check accepts any `bitcoin:` address and leaves it to the
    // send screen; a link without one is refused here.
    await platformSends(tester, 'bitcoin:');

    expect(find.text('home'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(container.read(addressStateProvider), isEmpty);
    expect(PendingPaymentLink.value.value, isNull, reason: 'dropped, not kept');
  });

  testWidgets('a link that is not a payment never navigates', (tester) async {
    await pumpApp(tester, lock: SessionLockState.unlocked);

    await platformSends(tester, 'https://evil.example/send-asset');

    expect(find.text('home'), findsOneWidget);
    expect(PendingPaymentLink.value.value, isNull);
  });
}
