import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('test/background_task');

  late List<String> events;
  late int? grant;
  late Object? refusal;

  setUp(() {
    events = [];
    grant = 7;
    refusal = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add('${call.method} ${call.arguments}');
      if (refusal != null) throw refusal!;
      return call.method == 'begin' ? grant : null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  BroadcastBackgroundTask tasks({
    TargetPlatform platform = TargetPlatform.iOS,
  }) => BroadcastBackgroundTask(channel: channel, platform: platform);

  /// The platform tells Dart that iOS took the time of task [id] back.
  Future<void> expire(int id) async {
    final done = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('expired', id)),
      (_) => done.complete(),
    );
    await done.future;
  }

  test(
    'on iOS, a task begins before the broadcast and ends after it',
    () async {
      final result = await tasks().run('bdk confirmSend', () async {
        events.add('broadcast');
        return 'txid';
      });

      expect(result, 'txid');
      expect(events, ['begin bdk confirmSend', 'broadcast', 'end 7']);
    },
  );

  test('a broadcast that fails ends its task and keeps its error', () async {
    final run = tasks().run<String>('lwk confirmSend', () async {
      events.add('broadcast');
      throw StateError('refused');
    });

    await expectLater(run, throwsA(isA<StateError>()));
    expect(events, ['begin lwk confirmSend', 'broadcast', 'end 7']);
  });

  test(
    'a task iOS took back is not ended again, and the broadcast goes on',
    () async {
      final background = tasks();
      final answer = Completer<String>();
      final run = background.run('sideswap:assetSwap', () => answer.future);
      await Future<void>.delayed(Duration.zero);

      await expire(7);
      expect(background.expired, 1);
      answer.complete('txid');

      expect(await run, 'txid');
      expect(events, ['begin sideswap:assetSwap']);
    },
  );

  test('an expiry of an ended task changes nothing', () async {
    final background = tasks();
    await background.run('bdk confirmSend', () async => 'txid');

    await expire(7);

    expect(background.expired, 0);
    expect(events, ['begin bdk confirmSend', 'end 7']);
  });

  test('without a task from iOS, the broadcast runs all the same', () async {
    grant = null;

    final result = await tasks().run('bdk confirmSend', () async => 'txid');

    expect(result, 'txid');
    expect(events, ['begin bdk confirmSend']);
  });

  test('a channel that fails never stops the broadcast', () async {
    refusal = PlatformException(code: 'no_time');

    final result = await tasks().run('bdk confirmSend', () async => 'txid');

    expect(result, 'txid');
    expect(events, ['begin bdk confirmSend']);
  });

  test('two broadcasts at once hold a task each', () async {
    var next = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add('${call.method} ${call.arguments}');
      return call.method == 'begin' ? ++next : null;
    });
    final background = tasks();
    final first = Completer<void>();

    final a = background.run('a', () => first.future);
    final b = background.run('b', () async {});
    await b;
    first.complete();
    await a;

    expect(events, ['begin a', 'begin b', 'end 2', 'end 1']);
  });

  test('on Android, nothing reaches the channel: no task is needed', () async {
    final result = await tasks(
      platform: TargetPlatform.android,
    ).run('bdk confirmSend', () async => 'txid');

    expect(result, 'txid');
    expect(events, isEmpty);
  });

  test('the shared instance follows the platform the app runs on', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    messenger.setMockMethodCallHandler(BroadcastBackgroundTask.defaultChannel, (
      call,
    ) async {
      events.add('${call.method} ${call.arguments}');
      return call.method == 'begin' ? 3 : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        BroadcastBackgroundTask.defaultChannel,
        null,
      ),
    );

    await BroadcastBackgroundTask.instance.run('x', () async {});

    expect(events, ['begin x', 'end 3']);
  });
}
