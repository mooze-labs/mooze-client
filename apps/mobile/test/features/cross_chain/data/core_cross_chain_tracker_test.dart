import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/cross_chain/data/core_cross_chain_tracker.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_transfer.dart';

import '../../../support/fake_mooze_core.dart';
import '../support/fake_cross_chain.dart';
import 'core_cross_chain_repository_test.dart' show transferDto;

const _walletId = 'wallet-1';

final _now = DateTime.utc(2026, 12, 5, 12);

BigInt _ms(DateTime t) => BigInt.from(t.millisecondsSinceEpoch);

CrossChainRefreshDto _refresh(
  List<CrossChainTransferDto> transfers, {
  Duration? wakeIn,
}) => CrossChainRefreshDto(
  transfers: transfers,
  changed: const [],
  finished: const [],
  nextWakeupMs: wakeIn == null ? null : _ms(_now.add(wakeIn)),
);

void main() {
  late FakeMoozeCore core;
  late CoreCrossChainTracker tracker;
  late List<List<CrossChainTransfer>> published;

  /// Builds the tracker inside the test, so its futures belong to the
  /// fake clock of the test zone.
  void build() {
    core = FakeMoozeCore();
    tracker = CoreCrossChainTracker(
      core: Future.value(core),
      walletId: Future.value(_walletId),
      now: () => _now,
      retryDelay: const Duration(seconds: 30),
    );
    published = [];
    tracker.transfers.listen(published.add);
  }

  /// A widget test, for its fake clock: `pump` moves the one-shot timers of
  /// the tracker.
  void trackerTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      build();
      await body(tester);
      tracker.dispose();
    });
  }

  final older = transferDto(id: 'old', createdAtMs: _ms(_now) - BigInt.one);
  final newer = transferDto(id: 'new', createdAtMs: _ms(_now));

  trackerTest('restore resumes tracking and publishes most recent first', (
    tester,
  ) async {
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [
      older,
      newer,
    ]);
    core.returns<CrossChainRefreshDto>(
      #sideshiftRefreshDue,
      _refresh([newer, older]),
    );

    await tracker.restore();

    expect(
      core.callsTo(#sideshiftRestore).single.arg<String>('walletId'),
      _walletId,
    );
    expect(core.count(#sideshiftRefreshDue), 1);
    expect(tracker.current.map((t) => t.id), ['new', 'old']);
    expect(published.first.map((t) => t.id), ['new', 'old']);
    expect(tracker.hasScheduledRefresh, isFalse);
  });

  // The core also records receives from other networks, which the app
  // does not offer; a test build may have stored some.
  trackerTest('publishes the sends only, never a receive the core kept', (
    tester,
  ) async {
    final receive = transferDto(
      id: 'receive',
      direction: TransferDirectionDto.receive,
    );
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [
      receive,
      newer,
    ]);
    core.returns<CrossChainRefreshDto>(
      #sideshiftRefreshDue,
      _refresh([newer, receive, older]),
    );

    await tracker.restore();

    expect(published.first.map((t) => t.id), ['new']);
    expect(tracker.current.map((t) => t.id), ['new', 'old']);
  });

  trackerTest('polls again at the wakeup the core asks for', (tester) async {
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [newer]);
    core.returns<CrossChainRefreshDto>(
      #sideshiftRefreshDue,
      _refresh([newer], wakeIn: const Duration(seconds: 15)),
    );

    await tracker.restore();
    expect(core.count(#sideshiftRefreshDue), 1);
    expect(tracker.hasScheduledRefresh, isTrue);

    await tester.pump(const Duration(seconds: 14));
    expect(core.count(#sideshiftRefreshDue), 1);
    await tester.pump(const Duration(seconds: 1));
    expect(core.count(#sideshiftRefreshDue), 2);
  });

  trackerTest('a failed poll is retried after 30 s while a transfer is open', (
    tester,
  ) async {
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [newer]);
    core.fails(#sideshiftRefreshDue, CoreErrorKind.network, once: true);
    core.returns<CrossChainRefreshDto>(#sideshiftRefreshDue, _refresh([newer]));

    await tracker.restore();
    expect(tracker.current.single.id, 'new');
    expect(tracker.hasScheduledRefresh, isTrue);

    await tester.pump(const Duration(seconds: 30));
    expect(core.count(#sideshiftRefreshDue), 2);
    expect(tracker.hasScheduledRefresh, isFalse);
  });

  trackerTest('a failed restore is retried, then the poll runs', (
    tester,
  ) async {
    core.fails(#sideshiftRestore, CoreErrorKind.session, once: true);
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [newer]);
    core.returns<CrossChainRefreshDto>(#sideshiftRefreshDue, _refresh([newer]));

    await tracker.restore();
    expect(core.count(#sideshiftRefreshDue), 0);
    expect(tracker.hasScheduledRefresh, isTrue);

    await tester.pump(const Duration(seconds: 30));
    expect(core.count(#sideshiftRestore), 2);
    expect(core.count(#sideshiftRefreshDue), 1);
    expect(tracker.current.single.id, 'new');
  });

  trackerTest('upsert shows a new transfer first and arms the poll', (
    tester,
  ) async {
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [older]);
    core.returns<CrossChainRefreshDto>(#sideshiftRefreshDue, _refresh([older]));
    await tracker.restore();

    core.returns<CrossChainRefreshDto>(
      #sideshiftRefreshDue,
      _refresh([newer, older], wakeIn: const Duration(seconds: 20)),
    );
    tracker.upsert(fakeTransfer(id: 'new', createdAt: _now));
    expect(tracker.current.map((t) => t.id), ['new', 'old']);
    await tester.pump();
    expect(core.count(#sideshiftRefreshDue), 2);
    expect(tracker.hasScheduledRefresh, isTrue);

    // A newer state of the same transfer replaces it.
    tracker.upsert(
      fakeTransfer(id: 'new', createdAt: _now, phase: CrossChainPhase.sending),
    );
    expect(tracker.current.first.phase, CrossChainPhase.sending);
    expect(tracker.current, hasLength(2));
  });

  trackerTest('dispose stops the timer', (tester) async {
    core.returns<List<CrossChainTransferDto>>(#sideshiftRestore, [newer]);
    core.returns<CrossChainRefreshDto>(
      #sideshiftRefreshDue,
      _refresh([newer], wakeIn: const Duration(seconds: 5)),
    );
    await tracker.restore();
    tracker.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(core.count(#sideshiftRefreshDue), 1);
  });
}
