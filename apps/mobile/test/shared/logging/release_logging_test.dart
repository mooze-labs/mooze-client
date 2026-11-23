import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/logging/release_logging.dart';
import 'package:mooze_mobile/shared/logging/structured_logger.dart';

/// The levels of the lines [build]'s logger prints for one record of each
/// level.
Future<List<String>> _printedLevels(
  ConsoleStructuredLogger Function() build,
) async {
  final lines = <String>[];
  await runZoned(
    () async {
      final logger = build();
      logger.debug('t', {});
      logger.info('t', {});
      logger.warn('t', {});
      logger.error('t', {});
      // The records reach the sink through a stream.
      await Future<void>.delayed(Duration.zero);
    },
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  return [for (final l in lines) (jsonDecode(l) as Map)['level'] as String];
}

void main() {
  group('the console sink of the structured logger', () {
    test('in release, only warnings and errors reach stdout', () async {
      expect(
        await _printedLevels(
          () => ConsoleStructuredLogger.forBuild(release: true),
        ),
        ['warn', 'error'],
      );
    });

    test('in a debug build, every level does', () async {
      expect(
        await _printedLevels(
          () => ConsoleStructuredLogger.forBuild(release: false),
        ),
        ['debug', 'info', 'warn', 'error'],
      );
    });

    test('the app builds its logger for the build mode', () {
      final providers = File('lib/app/di/v2_providers.dart').readAsStringSync();

      expect(providers, contains('ConsoleStructuredLogger.forBuild()'));
      expect(providers, isNot(contains('ConsoleStructuredLogger()')));
    });
  });

  group('debugPrint', () {
    late DebugPrintCallback original;
    late List<String?> printed;

    setUp(() {
      original = debugPrint;
      printed = [];
      debugPrint = (message, {wrapWidth}) => printed.add(message);
    });

    tearDown(() => debugPrint = original);

    test('writes nothing in release', () {
      silenceDebugPrintInRelease(release: true);

      debugPrint('wallet state');

      expect(printed, isEmpty);
    });

    test('still prints in a debug build', () {
      silenceDebugPrintInRelease(release: false);

      debugPrint('wallet state');

      expect(printed, ['wallet state']);
    });

    test('main silences it before anything else runs', () {
      final main = File('lib/main.dart').readAsStringSync();
      final body = main.substring(main.indexOf('void main() async {'));

      expect(body.split('\n')[1].trim(), 'silenceDebugPrintInRelease();');
    });
  });
}
