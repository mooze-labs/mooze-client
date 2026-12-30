import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app reaches SideShift through the Mooze backend, which holds the
/// SideShift credentials and sends the user's IP itself (it reads it from
/// the connection). Code in lib/ must therefore never name the credentials,
/// set SideShift's auth headers, call sideshift.ai, or set an IP header: a
/// value the app sets could be forged, and the backend ignores it.
///
/// The one direct call, the public read of a transfer's live status, is in
/// mooze-core, never here (see its `sideshift_no_provider_credentials`).
void main() {
  late List<File> dartFiles;

  setUpAll(() {
    dartFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(dartFiles, isNotEmpty, reason: 'run from apps/mobile');
  });

  // Comments may name what the backend does; code may not.
  String codeOnly(String source) => source
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('//'))
      .join('\n')
      .toLowerCase();

  List<String> offendersOf(List<String> needles) => [
    for (final file in dartFiles)
      if (needles.any(codeOnly(file.readAsStringSync()).contains)) file.path,
  ];

  test('no SideShift credential, auth header or direct API URL in lib/', () {
    final offenders = offendersOf([
      'sideshift_secret',
      'sideshift_affiliate_id',
      'affiliateid',
      'x-sideshift-secret',
      'x-sideshift-key',
      'x-sideshift-signature',
      'x-sideshift-timestamp',
      'sideshift.ai/api',
    ]);
    expect(offenders, isEmpty, reason: '$offenders');
  });

  test('the app never sets an end-user IP header', () {
    final offenders = offendersOf([
      "'x-user-ip'",
      '"x-user-ip"',
      "'x-forwarded-for'",
      '"x-forwarded-for"',
      "'cf-connecting-ip'",
      '"cf-connecting-ip"',
      "'x-real-ip'",
      '"x-real-ip"',
    ]);
    expect(offenders, isEmpty, reason: '$offenders');
  });

  test('the checks see the code they guard', () {
    // Guards against a vacuous pass: the scan reads real sources.
    final scanned = dartFiles.map((f) => f.path).toList();
    expect(scanned.any((p) => p.contains('features/cross_chain/')), isTrue);
  });
}
