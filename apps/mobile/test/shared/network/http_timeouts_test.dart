import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/api_pix_payment_link_repository.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/api_pix_withdrawal_repository.dart';
import 'package:mooze_mobile/services/update_service.dart';
import 'package:mooze_mobile/shared/network/http_timeouts.dart';

void main() {
  test('the Dart clients use the limits of the core', () {
    expect(httpConnectTimeout, const Duration(seconds: 10));
    expect(httpRequestTimeout, const Duration(seconds: 30));
  });

  test('the Pix hub clients connect within the shared limit, and wait for '
      'the answer no longer than 30 s', () {
    final withdrawal = ApiPixWithdrawalRepository.createDio(
      baseUrl: 'https://api.test',
    ).options;
    final link = ApiPixPaymentLinkRepository.createDio(
      baseUrl: 'https://links.test',
    ).options;
    for (final options in [withdrawal, link]) {
      expect(options.connectTimeout, httpConnectTimeout);
      expect(options.receiveTimeout! <= httpRequestTimeout, isTrue);
      expect(options.sendTimeout, isNotNull);
    }
  });

  testWidgets('the update check gives up on a stalled host after 30 s', (
    tester,
  ) async {
    Object? error;
    var done = false;
    http.runWithClient(() {
      UpdateService()
          .getUpdateData()
          .then<void>((_) {}, onError: (Object e) => error = e)
          .whenComplete(() => done = true);
    }, () => MockClient((_) => Completer<http.Response>().future));

    await tester.pump(const Duration(seconds: 29));
    expect(done, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(done, isTrue);
    expect(error, isA<TimeoutException>());
  });
}
