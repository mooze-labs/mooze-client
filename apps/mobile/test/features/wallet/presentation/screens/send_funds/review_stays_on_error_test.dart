import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/partially_signed_transaction_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/screens/send_funds/review_transaction_screen.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/review_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/prices/providers/currency_controller_provider.dart';

import '../../../../../support/fake_mooze_core.dart';
import '../../../../../support/fake_prices.dart';
import '../../../../../support/fake_wallet.dart';
import '../../../../../support/pump_app.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';
const _form = '/send-asset';
const _review = '/send-funds/review-simple';
const _cover = '/cover';
const _typedAmount = '0,00025';

/// The send form: the fields hold what the user typed.
class _Form extends ConsumerWidget {
  const _Form();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Column(
      children: [
        TextField(controller: ref.watch(addressControllerProvider)),
        TextField(controller: ref.watch(amountControllerProvider)),
        const ReviewButton(),
      ],
    ),
  );
}

/// The review of a Liquid send shows the transaction the wallet built. It
/// closes itself only when the form changes under it, and then only itself;
/// a first load or an error stays until the user goes back.
void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// Home, then the send form of 25 000 sats of L-BTC to a Liquid address.
  /// The wallet builds every review as `lq-draft-N`. From the first build
  /// with [failFirstBuild], or once the returned function is called, every
  /// build fails with a core error.
  Future<(TestApp, FakeWallet, void Function())> onForm(
    WidgetTester tester, {
    bool failFirstBuild = false,
  }) async {
    final wallet = await FakeWallet.connect();
    var fail = failFirstBuild;
    var drafts = 0;
    wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
      if (fail) throw coreError(CoreErrorKind.network, 'node unreachable');
      final request = call.arg<SendRequestDto>('request');
      return draftDto(
        id: 'lq-draft-${++drafts}',
        destination: request.destination,
        amountSat: request.amountSat.toInt(),
        feeSat: 26,
        chain: ChainDto.liquid,
      );
    });
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('home')),
      routes: [
        GoRoute(path: _form, builder: (_, _) => const _Form()),
        GoRoute(
          path: _review,
          builder: (_, _) => const ReviewTransactionScreen(),
        ),
      ],
      stubs: const [_cover],
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.lbtc;
        c.read(addressStateProvider.notifier).state = _lq;
        c.read(amountStateProvider.notifier).state = 25000;
        c.read(addressControllerProvider).text = _lq;
        c.read(amountControllerProvider).text = _typedAmount;
      },
    );
    app.router.push(_form);
    await app.settle(tester);
    return (app, wallet, () => fail = true);
  }

  /// Opens the review as Review does: once the draft is built.
  Future<void> review(WidgetTester tester, TestApp app) async {
    await app.read(psbtProvider.future);
    app.router.push(_review);
    await app.settle(tester);
  }

  String location(TestApp app) =>
      app.router.routerDelegate.currentConfiguration.last.matchedLocation;

  /// The form is on top, with what the user typed.
  void expectFormIntact(TestApp app) {
    expect(location(app), _form);
    expect(find.byType(ReviewTransactionScreen), findsNothing);
    expect(find.byType(_Form), findsOneWidget);
    expect(find.text(_lq), findsOneWidget);
    expect(find.text(_typedAmount), findsOneWidget);
    expect(app.read(selectedAssetProvider), Asset.lbtc);
    expect(app.read(addressStateProvider), _lq);
    expect(app.read(amountStateProvider), 25000);
  }

  testWidgets('a review whose transaction cannot be built stays with its '
      'error and Back until the user goes back to the form, input intact', (
    tester,
  ) async {
    final (app, wallet, _) = await onForm(tester, failFirstBuild: true);

    // Opened before its transaction is built: it loads, then fails.
    app.router.push(_review);
    await app.settle(tester, frames: 50);

    expect(wallet.core.count(#liquidPrepareSend), 1);
    expect(location(app), _review);
    expect(find.text(t.wallet_send_prepare_error), findsOneWidget);
    // The copy of the error's type: the core's text stays in the logs.
    expect(find.text(t.wallet_errors_tx_cannot_finalize), findsOneWidget);
    expect(find.textContaining('node unreachable'), findsNothing);
    expect(find.text(t.common_back), findsOneWidget);

    await tester.tap(find.text(t.common_back));
    await app.settle(tester);

    expectFormIntact(app);
    await app.close(tester);
  });

  testWidgets('an exception while building stays on screen too', (
    tester,
  ) async {
    final wallet = await FakeWallet.connect();
    final app = await pumpApp(
      tester,
      home: const Scaffold(body: Text('home')),
      routes: [
        GoRoute(
          path: _review,
          builder: (_, _) => const ReviewTransactionScreen(),
        ),
      ],
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        psbtProvider.overrideWith(
          (ref) => Future.error(StateError('wallet not loaded')),
        ),
      ],
    );
    app.router.push(_review);
    await app.settle(tester, frames: 50);

    expect(location(app), _review);
    expect(find.text(t.wallet_send_prepare_error), findsOneWidget);
    expect(find.text(t.wallet_send_review_prepare_error), findsOneWidget);
    expect(find.textContaining('wallet not loaded'), findsNothing);

    await tester.tap(find.text(t.common_back));
    await app.settle(tester);
    expect(location(app), '/');
    await app.close(tester);
  });

  testWidgets('a review opened while its transaction is built waits for it', (
    tester,
  ) async {
    final (app, wallet, _) = await onForm(tester);
    final build = wallet.core.hold<SendDraftDto>(#liquidPrepareSend);

    app.router.push(_review);
    await app.settle(tester, frames: 30);
    expect(location(app), _review);
    expect(find.text(t.wallet_send_preparing), findsOneWidget);

    build.release(
      draftDto(
        id: 'lq-draft-1',
        destination: _lq,
        amountSat: 25000,
        feeSat: 26,
        chain: ChainDto.liquid,
      ),
    );
    await app.settle(tester);
    expect(location(app), _review);
    expect(find.text(t.wallet_send_preparing), findsNothing);
    expect(find.text('25.000 sats'), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a form change under the review goes back to the form once, '
      'even when the new transaction cannot be built', (tester) async {
    final (app, wallet, failBuilds) = await onForm(tester);
    await review(tester, app);
    expect(location(app), _review);
    expect(find.text('25.000 sats'), findsOneWidget);

    // A payment link applied over the review, for one.
    failBuilds();
    app.read(amountStateProvider.notifier).state = 30000;
    await app.settle(tester, frames: 30);

    expect(wallet.core.count(#liquidPrepareSend), 2);
    expect(location(app), _form);
    expect(find.byType(ReviewTransactionScreen), findsNothing);
    expect(find.byType(_Form), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a form change while a route covers the review closes neither '
      'that route nor the form; the review leaves once back on top', (
    tester,
  ) async {
    final (app, wallet, _) = await onForm(tester);
    await review(tester, app);
    app.router.push(_cover);
    await app.settle(tester);

    app.read(amountStateProvider.notifier).state = 30000;
    await app.settle(tester, frames: 30);

    expect(wallet.core.count(#liquidPrepareSend), 2);
    expect(location(app), _cover);
    expect(find.text('stub $_cover'), findsOneWidget);

    // Back on top, the review shows no transaction the user did not
    // review: it goes back to the form.
    app.router.pop();
    await app.settle(tester, frames: 30);

    expect(location(app), _form);
    expect(find.byType(ReviewTransactionScreen), findsNothing);
    expect(find.byType(_Form), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a payment link that changes the form and opens a new one over '
      'the review leaves that new form on top', (tester) async {
    final (app, wallet, _) = await onForm(tester);
    await review(tester, app);

    // As the link consumer on home does: apply, then open the form.
    app.read(amountStateProvider.notifier).state = 30000;
    app.router.push(_cover);
    await app.settle(tester, frames: 30);

    expect(wallet.core.count(#liquidPrepareSend), 2);
    expect(location(app), _cover);
    expect(find.text('stub $_cover'), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a screen opened over the review in the frame the form changes '
      'stays on top; the review leaves once back on top', (tester) async {
    final (app, _, _) = await onForm(tester);
    await review(tester, app);
    final navigator = Navigator.of(
      tester.element(find.byType(ReviewTransactionScreen)),
    );

    // As an outcome screen opens: pushed after the frame's builds.
    app.read(amountStateProvider.notifier).state = 30000;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Text('outcome')),
      );
    });
    await app.settle(tester, frames: 30);

    expect(find.text('outcome'), findsOneWidget);

    navigator.pop();
    await app.settle(tester, frames: 30);
    expect(find.text('outcome'), findsNothing);
    expect(location(app), _form);
    expect(find.byType(ReviewTransactionScreen), findsNothing);
    await app.close(tester);
  });

  testWidgets('a review with nothing below it never pops when the form '
      'changes', (tester) async {
    final wallet = await FakeWallet.connect();
    var drafts = 0;
    wallet.core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
      final request = call.arg<SendRequestDto>('request');
      return draftDto(
        id: 'lq-draft-${++drafts}',
        destination: request.destination,
        amountSat: request.amountSat.toInt(),
        feeSat: 26,
        chain: ChainDto.liquid,
      );
    });
    final app = await pumpApp(
      tester,
      home: const ReviewTransactionScreen(),
      wallet: wallet,
      overrides: [
        seededPrices({Asset.btc: 500000}),
        currencySymbolProvider.overrideWithValue(r'R$'),
      ],
      before: (c) {
        c.read(selectedAssetProvider.notifier).state = Asset.lbtc;
        c.read(addressStateProvider.notifier).state = _lq;
        c.read(amountStateProvider.notifier).state = 25000;
      },
    );
    await app.settle(tester);
    expect(find.text('25.000 sats'), findsOneWidget);

    app.read(amountStateProvider.notifier).state = 30000;
    await app.settle(tester, frames: 30);

    expect(location(app), '/');
    expect(find.byType(ReviewTransactionScreen), findsOneWidget);
    expect(find.text('30.000 sats'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close(tester);
  });
}
