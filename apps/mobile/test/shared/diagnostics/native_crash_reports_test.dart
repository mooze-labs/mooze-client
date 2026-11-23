import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/diagnostics/crash_capture.dart';
import 'package:mooze_mobile/shared/diagnostics/native_crash_reports.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/temp_log_storage.dart';

const _channel = NativeCrashReports.defaultChannel;
const _address = 'bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh';
const _txid =
    '4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TempLogDevice device;
  late AppLoggerService logger;
  late SharedPreferences preferences;
  late List<Object?> asked;

  /// Answers `previousCrashes` with [reports], recording the arguments.
  void platformReports(List<Object?> reports) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          expect(call.method, 'previousCrashes');
          asked.add(call.arguments);
          return reports;
        });
  }

  NativeCrashReports reportsFor(TargetPlatform platform) => NativeCrashReports(
    logger: logger,
    preferences: preferences,
    platform: platform,
  );

  setUp(() async {
    device = TempLogDevice();
    logger = AppLoggerService.forTesting(device.storage());
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    asked = [];
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    logger.dispose();
    device.dispose();
  });

  test(
    'each crash the platform reports is a critical entry, redacted',
    () async {
      platformReports([
        {
          'time': DateTime.utc(2026, 11, 20, 8).millisecondsSinceEpoch,
          'kind': 'native_crash',
          'detail': 'signal 6 while sending to $_address, tx $_txid',
        },
        {
          'time': DateTime.utc(2026, 11, 21, 9).millisecondsSinceEpoch,
          'kind': 'anr',
        },
      ]);

      await reportsFor(TargetPlatform.android).collect();

      expect(asked, [
        {'since': 0},
      ]);
      final crashes = logger.logs;
      expect(crashes, hasLength(2));
      expect(crashes.every((e) => e.level == LogLevel.critical), isTrue);
      expect(crashes.every((e) => e.tag == CrashCapture.tag), isTrue);
      expect(
        crashes.first.message,
        'An earlier run ended in a native crash at 2026-11-20T08:00:00.000Z',
      );
      expect(
        crashes.first.error,
        'signal 6 while sending to bc1qxy…0wlh, tx [hex hidden]',
      );
      expect(crashes.last.message, contains('ANR'));
      expect(crashes.last.error, isNull);
    },
  );

  test('asks only for what ended after the last crash kept, and keeps none '
      'twice', () async {
    platformReports([
      {'time': 1000, 'kind': 'java_crash'},
      {'time': 2000, 'kind': 'start_failure'},
    ]);
    await reportsFor(TargetPlatform.android).collect();
    expect(preferences.getInt(NativeCrashReports.cursorKey), 2000);

    // iOS does not filter: what it hands over again is dropped here.
    platformReports([
      {'time': 2000, 'kind': 'start_failure'},
      {'time': 3000, 'kind': 'native_crash'},
    ]);
    await reportsFor(TargetPlatform.iOS).collect();

    expect(asked.last, {'since': 2000});
    expect(logger.logs.map((e) => e.message), [
      contains('Java crash'),
      contains('failure to start'),
      contains('native crash'),
    ]);
    expect(preferences.getInt(NativeCrashReports.cursorKey), 3000);
  });

  test('no crash leaves the cursor alone', () async {
    platformReports([]);

    await reportsFor(TargetPlatform.iOS).collect();

    expect(logger.logs, isEmpty);
    expect(preferences.getInt(NativeCrashReports.cursorKey), isNull);
  });

  test('a report it cannot read is skipped, the others kept', () async {
    platformReports([
      'not a map',
      {'time': '1000', 'kind': 'anr'},
      {'time': 1000},
      {'time': 1500, 'kind': 'something new', 'detail': 42},
    ]);

    await reportsFor(TargetPlatform.android).collect();

    final crash = logger.logs.single;
    expect(crash.message, startsWith('An earlier run ended in a crash at'));
    expect(crash.error, isNull);
  });

  test('a long description is cut', () async {
    platformReports([
      {'time': 1000, 'kind': 'anr', 'detail': 'x' * 5000},
    ]);

    await reportsFor(TargetPlatform.android).collect();

    expect('${logger.logs.single.error}'.length, 500);
  });

  test('a platform error or a missing channel changes nothing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (_) async {
          throw PlatformException(code: 'failed');
        });
    await reportsFor(TargetPlatform.android).collect();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    await reportsFor(TargetPlatform.iOS).collect();

    expect(logger.logs, isEmpty);
    expect(preferences.getInt(NativeCrashReports.cursorKey), isNull);
  });

  test('other platforms are not asked', () async {
    platformReports([
      {'time': 1000, 'kind': 'anr'},
    ]);

    await reportsFor(TargetPlatform.macOS).collect();

    expect(asked, isEmpty);
    expect(logger.logs, isEmpty);
  });
}
