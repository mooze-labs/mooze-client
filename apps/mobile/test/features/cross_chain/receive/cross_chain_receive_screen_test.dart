import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/receive/cross_chain_receive_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_coin_option.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/receive/cross_chain_network_option.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_conversion_scene.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/cross_chain_powered_by.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_qr_panel.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_meta_panel.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/inline_copy_button.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/providers.dart';
import 'package:mooze_mobile/shared/widgets.dart';
import 'package:mooze_mobile/utils/formatters.dart';

import '../../../support/fake_clock.dart';
import '../../../support/pump_app.dart';
import '../support/fake_cross_chain.dart';
import '../support/tracking_harness.dart';

final _t = lookupAppLocalizations(const Locale('pt'));
final _next = find.byKey(const ValueKey('cross_chain_receive_next'));
final _generate = find.byKey(const ValueKey('cross_chain_receive_generate'));
final _refundField = find.byKey(const ValueKey('cross_chain_receive_refund'));
final _memoField = find.byKey(const ValueKey('cross_chain_deposit_memo'));
final _addressField = find.byKey(const ValueKey('cross_chain_deposit_address'));

/// The copy button of a row of the deposit panel.
Finder _copyIn(Finder row) =>
    find.descendant(of: row, matching: find.byType(InlineCopyButton));

/// An address as the panel shows it: its start and its end.
String _short(String address) => truncateHashId(address, length: 6);
final _share = find.byKey(const ValueKey('cross_chain_deposit_share'));
final _warning = find.byKey(const ValueKey('cross_chain_deposit_warning'));
final _refundRow = find.byKey(const ValueKey('cross_chain_deposit_refund'));
final _refundAdd = find.byKey(const ValueKey('cross_chain_deposit_refund_add'));
final _notes = find.byKey(const ValueKey('cross_chain_deposit_rules'));
final _notesBody = find.byKey(const ValueKey('cross_chain_deposit_notes_body'));
final _refundSheet = find.byKey(
  const ValueKey('cross_chain_deposit_refund_form'),
);
final _sheetAddress = find.byKey(const ValueKey('cross_chain_refund_address'));
final _refundScope = find.byKey(
  const ValueKey('cross_chain_deposit_refund_scope'),
);
final _singleUse = find.byKey(const ValueKey('cross_chain_deposit_single_use'));
final _statusLine = find.byKey(
  const ValueKey('cross_chain_deposit_status_line'),
);
final _limits = find.byKey(const ValueKey('cross_chain_deposit_limits'));
final _statusCard = find.byKey(const ValueKey('cross_chain_deposit_status'));
final _timeline = find.byKey(const ValueKey('cross_chain_deposit_timeline'));
final _back = find.byType(BackButton);
Finder _coin(CrossChainCoin coin) =>
    find.byKey(ValueKey('cross_chain_receive_coin_${coin.name}'));
Finder _route(CrossChainCoin coin, CrossChainNetwork network) => find.byKey(
  ValueKey('cross_chain_receive_route_${coin.name}_${network.name}'),
);

/// "Etapa [step] de 3".
Finder _stepOf(int step) => find.text(_t.setup_confirm_seed_step(step, 3));

/// A public address of the TON Foundation, as a deposit address.
const _tonAddress = 'EQCD39VS5jcptHL8vMjEXrzGaRcCVYto7HUn4bpAOg8xqB2N';

/// Every route of the tests: USDT on TRON, Solana and TON, USDC on Base and
/// Stellar.
const _allRoutes = [
  tronInfo,
  solanaInfo,
  tonInfo,
  usdcBaseInfo,
  usdcStellarInfo,
];

void main() {
  late FakeCrossChainRepository repository;
  late FakeCrossChainTracker tracker;
  late FakeClock clock;
  late RecordedAnalytics analytics;

  setUp(() {
    repository = FakeCrossChainRepository();
    tracker = FakeCrossChainTracker();
    clock = FakeClock();
    analytics = RecordedAnalytics();
  });

  /// A receive of [coin] SideShift created now on [network], valid for
  /// [validFor].
  CrossChainTransfer created({
    String id = 'receive-1',
    CrossChainNetwork network = CrossChainNetwork.tron,
    CrossChainCoin coin = CrossChainCoin.usdt,
    Duration validFor = const Duration(days: 7),
    String? memo,
    String? refundAddress,
  }) => fakeTransfer(
    id: id,
    direction: CrossChainDirection.receive,
    network: network,
    coin: coin,
    fixedRate: false,
    createdAt: clock.now(),
    expiresAt: clock.now().add(validFor),
    depositAddress: switch (network) {
      CrossChainNetwork.tron => tronAddress,
      CrossChainNetwork.ton => _tonAddress,
      CrossChainNetwork.stellar => stellarAddress,
      CrossChainNetwork.base => evmAddress,
      _ => solanaAddress,
    },
    depositMemo: memo,
    depositAmount: null,
    settleAmount: null,
    amountUnits: null,
    counterpartyAddress: liquidAddress,
    refundAddress: refundAddress,
  );

  Future<TestApp> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
  }) async {
    final app = await pumpApp(
      tester,
      home: const CrossChainReceiveScreen(),
      clock: clock,
      size: size,
      stubs: ['/cross-chain/transfer/:id'],
      overrides: [
        ...trackingOverrides(repository: repository, tracker: tracker),
        analytics.providerOverride,
      ],
    );
    await app.read(analyticsProvider).start();
    await app.settle(tester);
    return app;
  }

  bool enabled(WidgetTester tester, Finder button) =>
      tester.widget<PrimaryButton>(button).isEnabled;

  bool generateEnabled(WidgetTester tester) => enabled(tester, _generate);

  Iterable<String> createCalls() =>
      repository.calls.where((c) => c.startsWith('createReceive'));

  Future<void> tapAndSettle(
    WidgetTester tester,
    TestApp app,
    Finder target,
  ) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle(tester);
  }

  /// Goes through the wizard to the refund step of [network]: the coin,
  /// Continue, the network, Continue.
  Future<void> chooseRoute(
    WidgetTester tester,
    TestApp app, {
    CrossChainCoin coin = CrossChainCoin.usdt,
    required CrossChainNetwork network,
  }) async {
    await tapAndSettle(tester, app, _coin(coin));
    await tapAndSettle(tester, app, _next);
    await tapAndSettle(tester, app, _route(coin, network));
    await tapAndSettle(tester, app, _next);
  }

  Future<void> chooseTron(WidgetTester tester, TestApp app) =>
      chooseRoute(tester, app, network: CrossChainNetwork.tron);

  /// Taps the button and waits out the scene of the new address (1.8 s).
  Future<void> generate(WidgetTester tester, TestApp app) async {
    await tester.tap(_generate);
    await app.settle(tester, frames: 25);
  }

  /// Opens the notes of the deposit, closed at first.
  Future<void> openNotes(WidgetTester tester, TestApp app) async {
    final header = find
        .descendant(of: _notes, matching: find.byType(InkWell))
        .first;
    await tester.ensureVisible(header);
    await tester.pump();
    await tester.tap(header);
    await app.settle(tester, frames: 30);
  }

  testWidgets('with one coin, starts on it, offers the networks of the core, '
      'and creates nothing until one is chosen', (tester) async {
    final app = await open(tester);

    expect(find.text(_t.cross_chain_receive_title), findsOneWidget);
    expect(_stepOf(1), findsOneWidget);
    // The only coin is chosen already.
    expect(
      tester.widget<CrossChainCoinOption>(_coin(CrossChainCoin.usdt)).selected,
      isTrue,
    );
    expect(_coin(CrossChainCoin.usdc), findsNothing);
    expect(enabled(tester, _next), isTrue);
    // No network before Continue.
    expect(find.text('TRON'), findsNothing);

    await tapAndSettle(tester, app, _next);
    expect(_stepOf(2), findsOneWidget);
    expect(find.text('TRON'), findsOneWidget);
    expect(find.text('Solana'), findsOneWidget);
    expect(find.text('USDT · TRC-20'), findsOneWidget);
    expect(find.text('USDT · SPL'), findsOneWidget);
    // No refund field before a network: it depends on the network.
    expect(_refundField, findsNothing);
    expect(_generate, findsNothing);
    expect(enabled(tester, _next), isFalse);

    await tester.tap(_next);
    await app.settle(tester);
    expect(_stepOf(2), findsOneWidget);
    expect(_refundField, findsNothing);
    expect(createCalls(), isEmpty);

    await tapAndSettle(
      tester,
      app,
      _route(CrossChainCoin.usdt, CrossChainNetwork.tron),
    );
    expect(enabled(tester, _next), isTrue);
    await tapAndSettle(tester, app, _next);
    expect(_stepOf(3), findsOneWidget);
    expect(generateEnabled(tester), isTrue);
    expect(_refundField, findsOneWidget);
    expect(find.text(_t.cross_chain_receive_refund_help), findsOneWidget);
    expect(
      find.text(_t.cross_chain_transfer_refund_hint('TRON')),
      findsOneWidget,
    );
    expect(createCalls(), isEmpty);
    await app.close(tester);
  });

  testWidgets('says the feature is unavailable when no network is offered', (
    tester,
  ) async {
    repository.networkList = const Right([]);
    final app = await open(tester);

    expect(
      find.text(_t.cross_chain_receive_networks_unavailable),
      findsOneWidget,
    );
    expect(find.text('TRON'), findsNothing);
    expect(_coin(CrossChainCoin.usdt), findsNothing);
    expect(enabled(tester, _next), isFalse);
    await app.close(tester);
  });

  group('a refund address', () {
    Future<void> typeRefund(WidgetTester tester, String text) async {
      await tester.enterText(_refundField, text);
      await tester.pump();
    }

    testWidgets('of another network, with spaces or malformed is refused '
        'before anything is created', (tester) async {
      final app = await open(tester);
      await chooseTron(tester, app);

      await typeRefund(tester, solanaAddress);
      await generate(tester, app);
      expect(
        find.text(_t.cross_chain_transfer_refund_issue_other_network('TRON')),
        findsOneWidget,
      );

      // Editing clears the issue until the next try.
      await typeRefund(tester, '$tronAddress ');
      expect(
        find.text(_t.cross_chain_transfer_refund_issue_other_network('TRON')),
        findsNothing,
      );
      await generate(tester, app);
      expect(
        find.text(_t.cross_chain_transfer_refund_issue_whitespace),
        findsOneWidget,
      );

      await typeRefund(tester, 'not-an-address');
      await generate(tester, app);
      expect(
        find.text(_t.cross_chain_transfer_refund_issue_malformed('TRON')),
        findsOneWidget,
      );
      // Still on the refund step, with no scene.
      expect(_stepOf(3), findsOneWidget);
      expect(find.byType(CrossChainReceiveScene), findsNothing);

      expect(createCalls(), isEmpty);
      expect(analytics.events, isEmpty);
      await app.close(tester);
    });

    testWidgets('on the network goes with the new transfer', (tester) async {
      final app = await open(tester);
      await chooseTron(tester, app);
      await typeRefund(tester, tronAddress);
      await generate(tester, app);

      expect(repository.calls, contains('createReceive:tron'));
      expect(tracker.current.single.refundAddress, tronAddress);
      await app.close(tester);
    });
  });

  testWidgets('shows where to send, with the limits, the warning and the '
      'time left, and follows the transfer', (tester) async {
    repository.receiveResult = Right(
      created(validFor: const Duration(days: 6, hours: 23, minutes: 30)),
    );
    final app = await open(tester);
    await chooseTron(tester, app);
    await generate(tester, app);
    await openNotes(tester, app);

    expect(repository.calls, contains('createReceive:tron'));
    // The tracker follows the new transfer from now on.
    expect(tracker.current.single.id, 'receive-1');

    expect(
      find.text(_t.cross_chain_receive_instructions_title('USDT', 'TRON')),
      findsOneWidget,
    );
    expect(
      find.text(_t.cross_chain_receive_warning('USDT', 'TRON')),
      findsOneWidget,
    );
    expect(find.text(_t.cross_chain_receive_arrives_as), findsOneWidget);
    expect(find.byType(PixQrPanel), findsOneWidget);
    // The address shows its start and its end, as the Pix code does.
    expect(
      find.descendant(
        of: _addressField,
        matching: find.text(_short(tronAddress)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _addressField,
        matching: find.text(_t.cross_chain_receive_address_label),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _limits, matching: find.text('20 – 60.000 USDT')),
      findsOneWidget,
    );
    expect(
      find.text(_t.cross_chain_receive_countdown_days(6, 23)),
      findsOneWidget,
    );
    expect(find.text(_t.cross_chain_phase_awaiting_deposit), findsOneWidget);
    // As the Pix deposit: the share closes the panel, and the provider the
    // page.
    expect(
      find.descendant(
        of: _share,
        matching: find.text(_t.cross_chain_receive_share_subtitle('USDT')),
      ),
      findsOneWidget,
    );
    expect(find.byType(CrossChainPoweredBy), findsOneWidget);
    expect(_statusCard, findsNothing);
    // Nothing to tap at the bottom while the address waits.
    expect(find.byType(PrimaryButton), findsNothing);
    // No memo on TRON.
    expect(find.text(_t.cross_chain_receive_memo), findsNothing);
    expect(find.text(_t.cross_chain_receive_memo_warning), findsNothing);

    // The status is live.
    tracker.emit([
      created(
        validFor: const Duration(days: 6, hours: 23, minutes: 30),
      ).copyWithPhase(CrossChainPhase.depositDetected),
    ]);
    await app.settle(tester);
    // The deposit arrived: the address leaves the screen, so nobody pays it
    // a second time, and the progress takes its place.
    expect(find.byType(PixQrPanel), findsNothing);
    expect(_addressField, findsNothing);
    expect(_share, findsNothing);
    expect(
      find.descendant(
        of: _statusCard,
        matching: find.text(_t.cross_chain_phase_deposit_detected),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _statusCard,
        matching: find.text(_t.cross_chain_transfer_note_deposit_detected),
      ),
      findsOneWidget,
    );
    expect(_timeline, findsOneWidget);
    // The page follows the transfer itself: no button leads away from it.
    expect(find.byType(PrimaryButton), findsNothing);
    await app.close(tester);
  });

  testWidgets('shows the memo with its warning when the network needs one', (
    tester,
  ) async {
    repository.receiveResult = Right(created(memo: '7731905'));
    final app = await open(tester);
    await chooseTron(tester, app);
    await generate(tester, app);
    await openNotes(tester, app);

    expect(find.text(_t.cross_chain_receive_memo), findsOneWidget);
    expect(find.text('7731905'), findsOneWidget);
    expect(find.text(_t.cross_chain_receive_memo_warning), findsOneWidget);
    await app.close(tester);
  });

  group('the deposit page', () {
    /// Records what reaches the clipboard and the share sheet.
    ({List<String> copied, List<String?> shared}) recordPlatform(
      WidgetTester tester,
    ) {
      final copied = <String>[];
      final shared = <String?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      const share = MethodChannel('dev.fluttercommunity.plus/share');
      messenger.setMockMethodCallHandler(share, (call) async {
        shared.add((call.arguments as Map)['text'] as String?);
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMethodCallHandler(share, null);
      });
      return (copied: copied, shared: shared);
    }

    testWidgets('warns that a payment could be lost only without a refund '
        'address', (tester) async {
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);
      await openNotes(tester, app);

      expect(_warning, findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_warning('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(_refundRow, findsNothing);
      expect(_refundScope, findsNothing);
      expect(
        find.descendant(
          of: _singleUse,
          matching: find.text(_t.cross_chain_receive_single_use_rule),
        ),
        findsOneWidget,
      );
      // The phase and the time left top the QR code.
      expect(
        find.descendant(
          of: _statusLine,
          matching: find.text(_t.cross_chain_phase_awaiting_deposit),
        ),
        findsOneWidget,
      );
      expect(
        tester.getRect(_statusLine).bottom,
        lessThan(tester.getRect(find.byType(PixQrPanel)).top),
      );
      await app.close(tester);
    });

    testWidgets('with a refund address, shows it, and a neutral line in '
        'place of the warning', (tester) async {
      const refund = 'TJRyWwFs9wTFGZg3JbrVriFbNfCug5tDeC';
      repository.receiveResult = Right(created(refundAddress: refund));
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);
      await openNotes(tester, app);

      expect(_warning, findsNothing);
      expect(
        find.text(_t.cross_chain_receive_warning('USDT', 'TRON')),
        findsNothing,
      );
      // The refund covers neither another coin nor another network.
      expect(
        find.descendant(
          of: _refundScope,
          matching: find.text(
            _t.cross_chain_receive_refund_scope('USDT', 'TRON'),
          ),
        ),
        findsOneWidget,
      );
      // A refund changes nothing on the single payment.
      expect(_singleUse, findsOneWidget);
      // Nothing left to add.
      expect(_refundAdd, findsNothing);
      expect(
        find.descendant(
          of: _refundRow,
          matching: find.text(_t.cross_chain_receive_refund_row),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _refundRow, matching: find.text('TJRyWw...g5tDeC')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('without a refund address, takes one in a sheet, and the '
        'warning gives way to the neutral line', (tester) async {
      const refund = 'TJRyWwFs9wTFGZg3JbrVriFbNfCug5tDeC';
      repository.receiveResult = Right(created());
      repository.refundResult = Right(created(refundAddress: refund));
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);
      await openNotes(tester, app);

      expect(_warning, findsOneWidget);
      expect(_refundRow, findsNothing);
      await tester.ensureVisible(_refundAdd);
      await tapAndSettle(
        tester,
        app,
        find.descendant(of: _refundAdd, matching: find.byType(TextButton)),
      );
      // The sheet says what the address is for while the deposit waits.
      expect(_refundSheet, findsOneWidget);
      expect(find.text(_t.cross_chain_receive_refund_help), findsOneWidget);

      await tester.enterText(_sheetAddress, refund);
      await tapAndSettle(
        tester,
        app,
        find.text(_t.cross_chain_transfer_refund_submit),
      );

      expect(repository.calls, contains('setRefundAddress:receive-1'));
      expect(_refundSheet, findsNothing);
      expect(
        find.descendant(of: _refundRow, matching: find.text('TJRyWw...g5tDeC')),
        findsOneWidget,
      );
      expect(_refundAdd, findsNothing);
      expect(_warning, findsNothing);
      expect(_refundScope, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a refund address of another network never leaves the app, '
        'and the sheet stays open', (tester) async {
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);
      await openNotes(tester, app);

      await tester.ensureVisible(_refundAdd);
      await tapAndSettle(
        tester,
        app,
        find.descendant(of: _refundAdd, matching: find.byType(TextButton)),
      );
      await tester.enterText(_sheetAddress, evmAddress);
      await tapAndSettle(
        tester,
        app,
        find.text(_t.cross_chain_transfer_refund_submit),
      );

      expect(
        repository.calls.where((c) => c.startsWith('setRefundAddress')),
        isEmpty,
      );
      expect(_refundSheet, findsOneWidget);
      expect(_warning, findsOneWidget);
      await app.close(tester);
    });

    testWidgets('keeps the notes closed under a title with the coin and the '
        'network, and opens them on a tap', (tester) async {
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);

      // Inside the panel, closed: only the title shows.
      expect(
        find.descendant(of: find.byType(TxMetaPanel), matching: _notes),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_notes_title('USDT', 'TRON')),
        findsOneWidget,
      );
      expect(_notesBody, findsNothing);
      expect(_warning, findsNothing);
      expect(_singleUse, findsNothing);

      await openNotes(tester, app);
      expect(
        find.descendant(of: _notesBody, matching: _warning),
        findsOneWidget,
      );
      // A warning shows its icon in the warning color.
      expect(
        tester
            .widget<PixIcon>(
              find.descendant(of: _warning, matching: find.byType(PixIcon)),
            )
            .color,
        pixToneColor(tester.element(_warning), PixTone.warning),
      );
      expect(
        find.descendant(
          of: _singleUse,
          matching: find.text(_t.cross_chain_receive_single_use_rule),
        ),
        findsOneWidget,
      );
      // The route with the marks of the coins and the networks tops the
      // page, with what arrives in the wallet.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cross_chain_deposit_route')),
          matching: find.text(_t.cross_chain_receive_arrives_as),
        ),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('copies the whole address from its row', (tester) async {
      final platform = recordPlatform(tester);
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);

      await tapAndSettle(tester, app, _copyIn(_addressField));
      expect(platform.copied, [tronAddress]);
      await app.close(tester);
    });

    testWidgets('shares the address with its coin and network', (tester) async {
      final platform = recordPlatform(tester);
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);

      await tapAndSettle(tester, app, _share);
      expect(platform.shared, [
        _t.cross_chain_receive_share_text('USDT', 'TRON', tronAddress),
      ]);
      await app.close(tester);
    });

    testWidgets('shares the memo with the address on a memo network', (
      tester,
    ) async {
      final platform = recordPlatform(tester);
      repository.networkList = const Right(_allRoutes);
      repository.receiveResult = Right(
        created(
          network: CrossChainNetwork.stellar,
          coin: CrossChainCoin.usdc,
          memo: '7731905',
        ),
      );
      final app = await open(tester);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      await generate(tester, app);

      await tapAndSettle(tester, app, _share);
      expect(platform.shared, [
        _t.cross_chain_receive_share_text_memo(
          'USDC',
          'Stellar',
          stellarAddress,
          '7731905',
        ),
      ]);
      await app.close(tester);
    });

    testWidgets('follows the deposit to the end with the steps and the '
        'amounts', (tester) async {
      repository.receiveResult = Right(created());
      final app = await open(tester);
      await chooseTron(tester, app);
      await generate(tester, app);

      tracker.emit([
        created().copyWithPhase(
          CrossChainPhase.processing,
          deposited: '80',
          estimate: '78.48',
        ),
      ]);
      await app.settle(tester);
      expect(
        find.descendant(
          of: _statusCard,
          matching: find.text(_t.cross_chain_phase_processing),
        ),
        findsOneWidget,
      );
      // The address leaves the page, and its warnings with it.
      expect(_singleUse, findsNothing);
      expect(_warning, findsNothing);
      // The steps run down the panel, the next ones still ahead.
      for (final step in [
        _t.cross_chain_phase_awaiting_deposit,
        _t.cross_chain_phase_deposit_detected,
        _t.cross_chain_phase_processing,
        _t.cross_chain_phase_sending,
        _t.cross_chain_phase_completed,
      ]) {
        expect(
          find.descendant(of: _timeline, matching: find.text(step)),
          findsOneWidget,
          reason: step,
        );
      }
      expect(find.text('80 USDT'), findsOneWidget);
      expect(find.text('~78,48 USDT'), findsOneWidget);

      tracker.emit([
        created().copyWithPhase(
          CrossChainPhase.completed,
          deposited: '80',
          estimate: '78.48',
          settledUnits: 7848000000,
        ),
      ]);
      await app.settle(tester);
      expect(
        find.descendant(
          of: _statusCard,
          matching: find.text(_t.cross_chain_phase_completed),
        ),
        findsOneWidget,
      );
      expect(find.text('78,48 USDT'), findsOneWidget);
      expect(find.text('~78,48 USDT'), findsNothing);
      await app.close(tester);
    });
  });

  testWidgets('counts down to the expiry, then hides the address and makes '
      'a new transfer on request', (tester) async {
    repository.receiveResult = Right(
      created(validFor: const Duration(seconds: 90)),
    );
    final app = await open(tester);
    await chooseTron(tester, app);
    await generate(tester, app);
    expect(
      find.text(_t.cross_chain_receive_countdown_minutes(1, 30)),
      findsOneWidget,
    );

    clock.advance(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.text(_t.cross_chain_receive_countdown_minutes(1, 0)),
      findsOneWidget,
    );

    clock.advance(const Duration(seconds: 61));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(_t.cross_chain_receive_expired_title), findsOneWidget);
    // The address fades out.
    await app.settle(tester);
    expect(find.byType(PixQrPanel), findsNothing);
    expect(_addressField, findsNothing);

    // Never the old address again: a new transfer with a new one.
    repository.receiveResult = Right(
      created(id: 'receive-2', validFor: const Duration(days: 7)),
    );
    await tester.tap(find.text(_t.cross_chain_receive_new_address));
    await app.settle(tester);
    // Back on the refund step, on the same route.
    expect(find.text(_t.cross_chain_receive_title), findsOneWidget);
    expect(_stepOf(3), findsOneWidget);
    expect(
      find.text(_t.cross_chain_transfer_refund_hint('TRON')),
      findsOneWidget,
    );
    expect(generateEnabled(tester), isTrue);
    await generate(tester, app);

    expect(
      repository.calls.where((c) => c == 'createReceive:tron'),
      hasLength(2),
    );
    expect(tracker.current.map((t) => t.id), ['receive-2', 'receive-1']);
    expect(find.byType(PixQrPanel), findsOneWidget);
    await app.close(tester);
  });

  testWidgets('a refused creation shows its translated text and keeps the '
      'refund step', (tester) async {
    repository.receiveResult = const Left(
      CrossChainFailure(
        CrossChainErrorCode.tooManyOpenShifts,
        rawMessage: 'sideshift too_many_open_shifts: 5 open for TR7NHq',
      ),
    );
    final app = await open(tester);
    await chooseTron(tester, app);
    await generate(tester, app);

    expect(
      find.text(
        crossChainErrorCodeText(_t, CrossChainErrorCode.tooManyOpenShifts),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('TR7NHq'), findsNothing);
    expect(find.byType(PixQrPanel), findsNothing);
    expect(find.byType(CrossChainReceiveScene), findsNothing);
    expect(_stepOf(3), findsOneWidget);
    expect(_refundField, findsOneWidget);
    expect(generateEnabled(tester), isTrue);
    expect(tracker.current, isEmpty);
    expect(analytics.events.map((e) => e.name), [
      'cross_chain_receive_started',
      'cross_chain_receive_failed',
    ]);
    await app.close(tester);
  });

  testWidgets('tells analytics the network and the coin only', (tester) async {
    final app = await open(tester);
    await chooseTron(tester, app);
    await tester.enterText(_refundField, tronAddress);
    await generate(tester, app);

    expect(analytics.events.map((e) => e.name), [
      'cross_chain_receive_started',
      'cross_chain_receive_created',
    ]);
    for (final event in analytics.events) {
      expect(event.properties, {'network': 'tron', 'coin': 'usdt'});
    }
    await app.close(tester);
  });

  group('with USDT and USDC routes', () {
    setUp(() => repository.networkList = const Right(_allRoutes));

    /// On the coin step, picks [coin] and goes on to its networks.
    Future<void> chooseCoin(
      WidgetTester tester,
      TestApp app,
      CrossChainCoin coin,
    ) async {
      await tapAndSettle(tester, app, _coin(coin));
      await tapAndSettle(tester, app, _next);
    }

    testWidgets('asks for the coin first, then offers only its networks', (
      tester,
    ) async {
      final app = await open(tester);

      expect(
        find.text(
          _t.cross_chain_receive_step_coin_title +
              _t.cross_chain_receive_step_coin_highlight,
        ),
        findsOneWidget,
      );
      expect(_coin(CrossChainCoin.usdt), findsOneWidget);
      expect(_coin(CrossChainCoin.usdc), findsOneWidget);
      expect(
        find.text(_t.cross_chain_receive_coin_networks(3)),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_coin_networks(2)),
        findsOneWidget,
      );
      // No network before a coin: each coin has its own.
      expect(find.text('TRON'), findsNothing);
      expect(find.text('Base'), findsNothing);
      expect(enabled(tester, _next), isFalse);

      await chooseCoin(tester, app, CrossChainCoin.usdc);
      expect(
        find.text(
          _t.cross_chain_receive_step_network_title +
              _t.cross_chain_receive_step_network_highlight('USDC'),
        ),
        findsOneWidget,
      );
      expect(find.text('Base'), findsOneWidget);
      expect(find.text('Stellar'), findsOneWidget);
      // The coin under each network name.
      expect(find.text('USDC'), findsNWidgets(2));
      expect(find.text('TRON'), findsNothing);
      expect(find.text('TON'), findsNothing);

      await tapAndSettle(tester, app, _back);
      await chooseCoin(tester, app, CrossChainCoin.usdt);
      expect(find.text('TRON'), findsOneWidget);
      expect(find.text('Solana'), findsOneWidget);
      expect(find.text('TON'), findsOneWidget);
      expect(find.text('Base'), findsNothing);
      expect(find.text('Stellar'), findsNothing);

      // A network belongs to its coin: another coin drops it.
      await tapAndSettle(
        tester,
        app,
        _route(CrossChainCoin.usdt, CrossChainNetwork.tron),
      );
      expect(enabled(tester, _next), isTrue);
      await tapAndSettle(tester, app, _back);
      await chooseCoin(tester, app, CrossChainCoin.usdc);
      expect(enabled(tester, _next), isFalse);
      expect(
        tester
            .widgetList<CrossChainNetworkOption>(
              find.byType(CrossChainNetworkOption),
            )
            .where((option) => option.selected),
        isEmpty,
      );
      expect(_refundField, findsNothing);
      await app.close(tester);
    });

    testWidgets('puts the coins side by side, or one above the other with a '
        'large text on a small phone', (tester) async {
      double top(CrossChainCoin coin) => tester.getTopLeft(_coin(coin)).dy;

      var app = await open(tester);
      expect(top(CrossChainCoin.usdt), top(CrossChainCoin.usdc));
      await app.close(tester);

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      app = await open(tester, size: const Size(320, 640));
      expect(top(CrossChainCoin.usdt), lessThan(top(CrossChainCoin.usdc)));
      expect(tester.takeException(), isNull);
      // Every step fits the large text.
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      expect(_refundField, findsOneWidget);
      expect(tester.takeException(), isNull);
      await app.close(tester);
    });

    testWidgets('a USDC receive asks SideShift for USDC and says it arrives '
        'as USDT', (tester) async {
      repository.receiveResult = Right(
        created(network: CrossChainNetwork.base, coin: CrossChainCoin.usdc),
      );
      final app = await open(tester);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.base,
      );
      await generate(tester, app);
      await openNotes(tester, app);

      expect(repository.calls, contains('createReceive:base:usdc'));
      expect(tracker.current.single.coin, CrossChainCoin.usdc);
      expect(
        find.text(_t.cross_chain_receive_instructions_title('USDC', 'Base')),
        findsOneWidget,
      );
      expect(
        find.text(_t.cross_chain_receive_warning('USDC', 'Base')),
        findsOneWidget,
      );
      expect(find.text(_t.cross_chain_receive_arrives_as), findsOneWidget);
      expect(find.text(_short(evmAddress)), findsOneWidget);
      // The limits are in the coin the sender pays.
      expect(find.text('20 – 60.000 USDC'), findsOneWidget);
      expect(find.text(_t.cross_chain_receive_memo), findsNothing);
      await app.close(tester);
    });

    for (final (coin, network) in [
      (CrossChainCoin.usdt, CrossChainNetwork.ton),
      (CrossChainCoin.usdc, CrossChainNetwork.stellar),
    ]) {
      final name = network == CrossChainNetwork.ton ? 'TON' : 'Stellar';
      testWidgets('on $name, shows the memo as required, with its warning, '
          'and copies it', (tester) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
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
        repository.receiveResult = Right(
          created(network: network, coin: coin, memo: '7731905'),
        );
        final app = await open(tester);
        await chooseRoute(tester, app, coin: coin, network: network);
        expect(
          find.text(_t.cross_chain_transfer_refund_hint(name)),
          findsOneWidget,
        );
        // No refund memo with a new transfer: only an address that needs
        // none is safe here.
        expect(
          find.text(_t.cross_chain_transfer_refund_memo_hint),
          findsNothing,
        );
        expect(
          find.text(_t.cross_chain_receive_refund_memo_note),
          findsOneWidget,
        );
        await generate(tester, app);
        await openNotes(tester, app);

        expect(
          repository.calls,
          contains(
            'createReceive:${network.name}'
            '${coin == CrossChainCoin.usdc ? ':usdc' : ''}',
          ),
        );
        expect(find.text(_t.cross_chain_receive_memo), findsOneWidget);
        expect(find.text('7731905'), findsOneWidget);
        expect(find.text(_t.cross_chain_receive_memo_warning), findsOneWidget);
        // The title of the notes keeps the memo in view, closed or open.
        expect(
          find.text(_t.cross_chain_receive_notes_title_memo(coin.ticker, name)),
          findsOneWidget,
        );

        await tester.ensureVisible(_memoField);
        await tester.pump();
        await tester.tap(_copyIn(_memoField));
        await tester.pump();
        expect(copied, '7731905');
        await app.close(tester);
      });
    }

    testWidgets('never shows the address of a memo network that came '
        'without its memo', (tester) async {
      repository.receiveResult = Right(created(network: CrossChainNetwork.ton));
      final app = await open(tester);
      await chooseRoute(tester, app, network: CrossChainNetwork.ton);
      await generate(tester, app);

      expect(find.text(_t.cross_chain_receive_memo_missing), findsOneWidget);
      expect(find.byType(PixQrPanel), findsNothing);
      expect(_addressField, findsNothing);
      expect(find.text(_t.cross_chain_receive_new_address), findsOneWidget);
      await app.close(tester);
    });

    testWidgets('a refund address on Stellar is checked on Stellar', (
      tester,
    ) async {
      final app = await open(tester);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.stellar,
      );
      expect(
        find.text(_t.cross_chain_transfer_refund_hint('Stellar')),
        findsOneWidget,
      );

      // An EVM address is valid on Base, never on Stellar.
      await tester.enterText(_refundField, evmAddress);
      await tester.pump();
      await generate(tester, app);
      expect(
        find.text(
          _t.cross_chain_transfer_refund_issue_other_network('Stellar'),
        ),
        findsOneWidget,
      );
      expect(createCalls(), isEmpty);

      await tester.enterText(_refundField, stellarAddress);
      await tester.pump();
      await generate(tester, app);
      expect(repository.calls, contains('createReceive:stellar:usdc'));
      expect(tracker.current.single.refundAddress, stellarAddress);
      await app.close(tester);
    });

    testWidgets('tells analytics the coin of the route', (tester) async {
      final app = await open(tester);
      await chooseRoute(
        tester,
        app,
        coin: CrossChainCoin.usdc,
        network: CrossChainNetwork.base,
      );
      await generate(tester, app);

      expect(analytics.events.map((e) => e.name), [
        'cross_chain_receive_started',
        'cross_chain_receive_created',
      ]);
      for (final event in analytics.events) {
        expect(event.properties, {'network': 'base', 'coin': 'usdc'});
      }
      await app.close(tester);
    });
  });

  test('the receive events keep the network and drop everything else', () {
    for (final name in [
      'cross_chain_receive_started',
      'cross_chain_receive_created',
      'cross_chain_receive_failed',
    ]) {
      expect(
        sanitizeEvent(name, {
          'network': 'solana',
          'address': tronAddress,
          'amount': 100,
          'transfer_id': 'receive-1',
        })?.properties,
        {'network': 'solana'},
      );
      expect(
        sanitizeEvent(name, {
          'network': 'stellar',
          'coin': 'usdc',
          'address': stellarAddress,
        })?.properties,
        {'network': 'stellar', 'coin': 'usdc'},
      );
      // An unknown coin is dropped; the network stays.
      expect(
        sanitizeEvent(name, {'network': 'base', 'coin': 'dai'})?.properties,
        {'network': 'base'},
      );
      expect(sanitizeEvent(name, {'network': tronAddress}), isNull);
      expect(sanitizeEvent(name, const {}), isNull);
    }
    expect(screenForPath('/cross-chain/receive'), 'receive');
    expect(screenForPath('/cross-chain/transfer/receive-1'), isNull);
  });
}

extension on CrossChainTransfer {
  /// This transfer in [phase], as a refresh of the tracker brings it.
  CrossChainTransfer copyWithPhase(
    CrossChainPhase phase, {
    String? deposited,
    String? estimate,
    int? settledUnits,
  }) => CrossChainTransfer(
    id: id,
    direction: direction,
    network: network,
    coin: coin,
    phase: phase,
    status: status,
    fixedRate: fixedRate,
    createdAt: createdAt,
    updatedAt: updatedAt,
    expiresAt: expiresAt,
    depositAddress: depositAddress,
    depositMemo: depositMemo,
    depositMin: depositMin,
    depositMax: depositMax,
    depositAmount: deposited ?? depositAmount,
    settleAmount: estimate ?? settleAmount,
    amountUnits: settledUnits ?? amountUnits,
    counterpartyAddress: counterpartyAddress,
    refundAddress: refundAddress,
    depositHash: phase == CrossChainPhase.awaitingDeposit ? null : 'dd' * 32,
    isTerminal: phase.isTerminal,
  );
}
