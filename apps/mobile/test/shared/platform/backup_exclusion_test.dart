import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/platform/backup_exclusion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  PlatformException? refusal;

  setUp(() {
    calls = [];
    refusal = null;
    messenger.setMockMethodCallHandler(BackupExclusion.channel, (call) async {
      calls.add(call);
      if (refusal != null) throw refusal!;
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(BackupExclusion.channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('on iOS, asks the platform to exclude the path', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    await BackupExclusion.exclude('/support/logs');

    expect(calls, hasLength(1));
    expect(calls.single.method, 'exclude');
    expect(calls.single.arguments, '/support/logs');
  });

  test('on iOS, a refusal reaches the caller', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    refusal = PlatformException(code: 'exclude_failed');

    await expectLater(
      BackupExclusion.exclude('/support/logs'),
      throwsA(isA<PlatformException>()),
    );
  });

  test('on Android, does nothing: the manifest turns backups off', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    await BackupExclusion.exclude('/support/logs');

    expect(calls, isEmpty);
  });
}
