import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/sync_progress.dart';
import 'package:mooze_mobile/infra/core/first_sync_gate.dart';
import 'package:mooze_mobile/shared/platform/keep_awake.dart';

import '../../support/fake_mooze_core.dart';
import '../../support/fake_time.dart';

const _limit = Duration(seconds: 65);
const _ms = Duration(milliseconds: 1);

SyncProgressDto _addresses(int done) =>
    SyncProgressDto(step: SyncStepDto.addresses, done: done);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/keep_awake');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<bool> screen;
  late FakeMoozeCore core;
  late FirstSyncGate gate;

  setUp(() {
    screen = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      screen.add(call.arguments as bool);
      return null;
    });
    core = FakeMoozeCore();
    gate = FirstSyncGate(
      ChainDto.liquid,
      keepAwake: KeepAwake(channel: channel),
    )..core = core;
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('tells how far the sync of its chain is', () {
    expect(gate.progress, isNull);
    core.firstSyncs[ChainDto.bitcoin] = _addresses(20);
    expect(gate.progress, isNull);
    core.firstSyncs[ChainDto.liquid] = const SyncProgressDto(
      step: SyncStepDto.transactions,
      done: 300,
      total: 15000,
    );
    expect(
      gate.progress,
      const SyncProgress(SyncStep.transactions, done: 300, total: 15000),
    );
    expect(FirstSyncGate(ChainDto.liquid).progress, isNull);
  });

  testWidgets('a first sync gets all the time it needs, with the screen on', (
    tester,
  ) async {
    final sync = Completer<int>();
    Object? result;
    unawaited(gate.waitFor(sync.future, _limit).then((r) => result = r));
    core.firstSyncs[ChainDto.liquid] = _addresses(20);

    await tester.pump(FirstSyncGate.patience - _ms);
    expect(screen, isEmpty, reason: 'most of them end sooner');
    await tester.pump(_ms);
    await tester.pump(const Duration(minutes: 20));
    expect(result, isNull);
    expect(screen, [true]);

    core.firstSyncs.clear();
    sync.complete(7);
    await settleFakeTime(tester);
    expect(result, 7);
    expect(screen, [true, false]);
  });

  testWidgets('another sync that does not answer is given up at the limit', (
    tester,
  ) async {
    Object? error;
    unawaited(
      gate
          .waitFor(Completer<int>().future, _limit)
          .then<void>((_) {}, onError: (Object e) => error = e),
    );
    await tester.pump(_limit - _ms);
    expect(error, isNull);
    await tester.pump(_ms);
    expect(error, isA<TimeoutException>());
    expect(screen, isEmpty);
  });

  test('the screen stays on until the last of the chains ends', () async {
    final awake = KeepAwake(channel: channel);
    await awake.hold();
    await awake.hold();
    expect(screen, [true]);
    await awake.release();
    expect(screen, [true], reason: 'the other chain still imports');
    await awake.release();
    expect(screen, [true, false]);
    await awake.release();
    expect(screen, [true, false], reason: 'nobody held it');
  });

  testWidgets('a first sync that ends as it is looked at still lands', (
    tester,
  ) async {
    final sync = Completer<int>();
    Object? result;
    unawaited(gate.waitFor(sync.future, _limit).then((r) => result = r));
    core.firstSyncs[ChainDto.liquid] = _addresses(20);
    await tester.pump(_limit);
    core.firstSyncs.clear();
    await tester.pump(_limit);
    sync.complete(7);
    await settleFakeTime(tester);
    expect(result, 7);
  });

  testWidgets('a call waits for a short first sync, not for a long one', (
    tester,
  ) async {
    core.firstSyncs[ChainDto.liquid] = _addresses(20);
    final short = Completer<int>();
    final results = <Object>[];
    void listen(Future<int> call) => unawaited(
      call.then<void>(results.add, onError: (Object e) => results.add(e)),
    );
    listen(gate.run(() => short.future));
    await tester.pump(FirstSyncGate.patience - _ms);
    short.complete(1);
    await settleFakeTime(tester);
    expect(results, [1]);

    listen(gate.run(() => Completer<int>().future));
    await tester.pump(FirstSyncGate.patience);
    await settleFakeTime(tester);
    expect(results.last, isA<FirstSyncRunning>());
  });

  testWidgets('a call waits as long as it takes for anything else', (
    tester,
  ) async {
    final busy = Completer<int>();
    Object? result;
    unawaited(gate.run(() => busy.future).then((r) => result = r));
    await tester.pump(const Duration(minutes: 5));
    expect(result, isNull);
    busy.complete(3);
    await settleFakeTime(tester);
    expect(result, 3);
  });
}
