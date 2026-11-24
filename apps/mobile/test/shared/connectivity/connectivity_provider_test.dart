import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/sync/presentation/providers/sync_supervisor_provider.dart';
import 'package:mooze_mobile/shared/connectivity/providers/connectivity_provider.dart';
import 'package:mooze_mobile/shared/widgets/status_island.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../features/sync/sync_harness.dart';
import '../../support/fake_mooze_core.dart';

const _none = [ConnectivityResult.none];
const _wifi = [ConnectivityResult.wifi];

/// The network of the device, as connectivity_plus reports it. The stream
/// tells each change, as the platform does, unless the test changes the
/// network [silently].
class _FakeConnectivity implements Connectivity {
  _FakeConnectivity(this._results);

  List<ConnectivityResult> _results;
  final _changes = StreamController<List<ConnectivityResult>>.broadcast();

  void report(List<ConnectivityResult> results) {
    _results = results;
    _changes.add(results);
  }

  void silently(List<ConnectivityResult> results) => _results = results;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => _results;

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => _changes.stream;
}

/// The probe of the internet as the app runs it: the lookup of an IP
/// literal, which answers with no network at all.
Future<bool> _answersOffline() async => true;

void _lifecycle(List<AppLifecycleState> states) {
  for (final state in states) {
    TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(state);
  }
}

/// An open wallet whose Liquid service cannot connect, as offline, with its
/// supervisor, under the status island of the home. [device] reports the
/// network, and [probe] answers for the internet.
Future<(ProviderContainer, SyncHarness)> _pumpApp(
  WidgetTester tester, {
  required _FakeConnectivity device,
  Future<bool> Function() probe = _answersOffline,
}) async {
  _lifecycle(const [AppLifecycleState.resumed]);
  final core = FakeMoozeCore();
  core.fails(#liquidConnect, CoreErrorKind.network);
  final h = SyncHarness(core: core);
  await h.app.start();

  final container = ProviderContainer(
    overrides: [
      appLifecycleControllerProvider.overrideWith((ref) async => h.app),
      syncOrchestratorProvider.overrideWith((ref) async => h.sync),
      secureCredentialStoreProvider.overrideWithValue(h.credentials),
      loggerProvider.overrideWithValue(h.logger),
      clockProvider.overrideWithValue(h.clock),
      connectivityProvider.overrideWith(
        (ref) =>
            ConnectivityNotifier(connectivity: device, reachesInternet: probe),
      ),
    ],
  );
  // The app keeps the supervisor alive from its root.
  container.listen(syncSupervisorProvider, (_, _) {});

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) =>
            Theme(data: AppTheme.darkTheme(context), child: child!),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => StatusIsland(
              offline: ref.watch(isUsingCacheProvider),
              loading: false,
              loadingLabel: 'Sync',
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  return (container, h);
}

/// Lets the island morph to its state.
Future<void> _settleIsland(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tearDown(
  WidgetTester tester,
  ProviderContainer container,
  SyncHarness h,
) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  // Stops the sync ticker at once. The rest of the shutdown waits on the
  // fake time of the test and is left to end on its own.
  unawaited(h.dispose());
  await tester.pump(const Duration(minutes: 1));
}

bool _offline(ProviderContainer container) =>
    container.read(isUsingCacheProvider);

void main() {
  testWidgets('with no network, the offline tag stays while the supervisor '
      'retries, time passes and the app resumes', (tester) async {
    final device = _FakeConnectivity(_wifi);
    final (container, h) = await _pumpApp(tester, device: device);
    expect(_offline(container), isFalse);
    expect(find.byKey(StatusIsland.offlineKey), findsNothing);

    // Airplane mode.
    device.report(_none);
    await _settleIsland(tester);
    expect(_offline(container), isTrue);
    expect(find.text('Offline'), findsOneWidget);
    final connects = h.core.count(#liquidConnect);

    // Ten minutes: the periodic checks of the network, the retries of the
    // supervisor, and a trip to the background and back.
    for (var step = 1; step <= 20; step++) {
      if (step == 10) {
        _lifecycle(const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]);
        await tester.pump(const Duration(minutes: 2));
        _lifecycle(const [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);
      }
      await tester.pump(const Duration(seconds: 30));
      expect(_offline(container), isTrue, reason: 'after ${step * 30} s');
      expect(
        find.byKey(StatusIsland.offlineKey),
        findsOneWidget,
        reason: 'after ${step * 30} s',
      );
    }
    expect(find.text('Offline'), findsOneWidget);
    expect(
      h.core.count(#liquidConnect),
      greaterThan(connects + 2),
      reason: 'the supervisor kept trying to reconnect',
    );

    await _tearDown(tester, container, h);
  });

  testWidgets('when the network comes back, the tag goes away and the '
      'supervisor reconnects at once', (tester) async {
    final device = _FakeConnectivity(_wifi);
    final (container, h) = await _pumpApp(tester, device: device);
    device.report(_none);
    await tester.pump(const Duration(minutes: 3));
    expect(_offline(container), isTrue);
    final connects = h.core.count(#liquidConnect);

    device.report(_wifi);
    await tester.pump();
    expect(_offline(container), isFalse);
    expect(h.core.count(#liquidConnect), connects + 1);
    await _settleIsland(tester);
    expect(find.byKey(StatusIsland.offlineKey), findsNothing);

    await _tearDown(tester, container, h);
  });

  testWidgets('a change the stream missed shows at the next periodic check', (
    tester,
  ) async {
    final device = _FakeConnectivity(_wifi);
    final (container, h) = await _pumpApp(tester, device: device);
    device.report(_none);
    await _settleIsland(tester);
    expect(_offline(container), isTrue);

    device.silently(_wifi);
    await tester.pump(const Duration(seconds: 30));
    expect(_offline(container), isFalse);

    device.silently(_none);
    await tester.pump(const Duration(seconds: 30));
    expect(_offline(container), isTrue);

    await _tearDown(tester, container, h);
  });

  testWidgets('a probe that answers after the network went away does not '
      'bring the tag back', (tester) async {
    final answers = <Completer<bool>>[];
    Future<bool> probe() {
      final answer = Completer<bool>();
      answers.add(answer);
      return answer.future;
    }

    final device = _FakeConnectivity(_none);
    final (container, h) = await _pumpApp(tester, device: device, probe: probe);
    expect(_offline(container), isTrue);
    expect(answers, isEmpty, reason: 'no probe without a network');

    device.report(_wifi);
    await tester.pump();
    expect(answers, hasLength(1));
    device.report(_none);
    await tester.pump();
    answers.single.complete(true);
    await _settleIsland(tester);
    expect(_offline(container), isTrue);
    expect(find.byKey(StatusIsland.offlineKey), findsOneWidget);

    await _tearDown(tester, container, h);
  });
}
