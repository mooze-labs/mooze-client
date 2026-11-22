import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/diagnostics/boot_tracer.dart';

/// Returns the argument text of every `BootTracer.mark(...)` call in [source].
Iterable<String> _markCalls(String source) sync* {
  const needle = 'BootTracer.mark(';
  var from = 0;
  while (true) {
    final start = source.indexOf(needle, from);
    if (start < 0) return;
    var depth = 1;
    var i = start + needle.length;
    while (i < source.length && depth > 0) {
      final c = source[i];
      if (c == '(') depth++;
      if (c == ')') depth--;
      i++;
    }
    yield source.substring(start, i);
    from = i;
  }
}

void main() {
  tearDown(() {
    BootTracer.stop();
    BootTracer.debugEnabledForTest = false;
  });

  test('tracing is off unless a debug build opts in with a define', () {
    expect(kBootTraceEnabled, isFalse);
  });

  test('start creates no heartbeat timer when tracing is disabled', () {
    BootTracer.start();

    expect(BootTracer.isRunning, isFalse);
  });

  test('stop cancels the heartbeat when tracing is enabled', () {
    BootTracer.debugEnabledForTest = true;
    BootTracer.start();
    expect(BootTracer.isRunning, isTrue);

    BootTracer.stop();

    expect(BootTracer.isRunning, isFalse);
  });

  testWidgets('the heartbeat stops by itself after 30 seconds', (
    tester,
  ) async {
    BootTracer.debugEnabledForTest = true;
    BootTracer.start();

    await tester.pump(const Duration(seconds: 29));
    expect(BootTracer.isRunning, isTrue);

    await tester.pump(const Duration(seconds: 1));
    expect(BootTracer.isRunning, isFalse);
  });

  test('no trace mark carries an amount or a transaction id', () {
    final offenders = <String>[];
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      for (final call in _markCalls(file.readAsStringSync())) {
        final lower = call.toLowerCase();
        if (lower.contains('amount') || lower.contains('txid')) {
          offenders.add('${file.path}: $call');
        }
      }
    }

    expect(offenders, isEmpty);
  });
}
