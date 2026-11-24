import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';

import '../../support/log_capture.dart';

void main() {
  const address = 'bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq';
  final txid = 'ab' * 32;

  test('a caught error is logged as a warning, its text redacted', () async {
    final logs = LogCapture();

    AppLoggerService().caught(
      'Probe',
      'send record not saved',
      StateError('broadcast of $txid to $address for 150000 sats failed'),
      stackTrace: StackTrace.fromString('#0 send ($address)'),
    );

    final [entry] = await logs.of('Probe');
    expect(entry.level, LogLevel.warning);
    expect(entry.message, 'send record not saved');
    final error = '${entry.error}';
    expect(error, contains('broadcast of'));
    expect(error, isNot(contains(txid)));
    expect(error, isNot(contains(address)));
    expect(error, isNot(contains('150000')));
    expect('${entry.stackTrace}', isNot(contains(address)));
  });

  test('a cosmetic failure is logged at the level given', () async {
    final logs = LogCapture();

    AppLoggerService().caught(
      'Probe',
      'cover not painted',
      Exception('no engine'),
      level: LogLevel.debug,
    );
    AppLoggerService().caught(
      'Probe',
      'record not saved',
      Exception('disk full'),
      level: LogLevel.error,
    );

    expect((await logs.of('Probe')).map((e) => e.level), [
      LogLevel.debug,
      LogLevel.error,
    ]);
  });
}
