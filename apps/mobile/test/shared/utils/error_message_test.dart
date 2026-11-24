import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart'
    show CoreError, CoreErrorKind;
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/exceptions/user_friendly_exception.dart';
import 'package:mooze_mobile/shared/utils/error_message.dart';

void main() {
  late BuildContext ctx;
  late AppLocalizations t;

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (c) {
            ctx = c;
            t = AppLocalizations.of(c);
            return const SizedBox();
          },
        ),
      ),
    );
  }

  testWidgets('never leaks raw exception text', (tester) async {
    await pump(tester);
    final msg = humanizeError(ctx, Exception('SQLITE_CONSTRAINT at row 3'));
    expect(msg, t.error_something_went_wrong);
    expect(msg.contains('SQLITE'), isFalse);
  });

  testWidgets('maps families to the existing copy', (tester) async {
    await pump(tester);
    expect(humanizeError(ctx, const SocketException('x')), t.error_no_internet);
    expect(
      humanizeError(
        ctx,
        DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.connectionTimeout,
        ),
      ),
      t.error_no_internet,
    );
    expect(
      humanizeError(
        ctx,
        DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: RequestOptions(path: '/'), statusCode: 503),
        ),
      ),
      t.error_something_went_wrong,
    );
    expect(
      humanizeError(ctx, const StorageFailure('disk full')),
      t.error_load_data,
    );
  });

  // Product decision: the user is never told that the API or a server
  // failed. Every server answer, a refused session and a service failure
  // read as the generic text.
  testWidgets('a server or API problem reads as the generic text', (tester) async {
    await pump(tester);
    DioException status(int code) => DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.badResponse,
          response: Response(requestOptions: RequestOptions(path: '/'), statusCode: code),
        );
    for (final code in [400, 401, 403, 404, 500, 502, 503]) {
      expect(humanizeError(ctx, status(code)), t.error_something_went_wrong, reason: '$code');
    }
    expect(humanizeError(ctx, const CredentialFailure('bad token')), t.error_something_went_wrong);
    expect(humanizeError(ctx, const SessionFailure('expired')), t.error_something_went_wrong);
    expect(
      humanizeError(ctx, const CoreError(kind: CoreErrorKind.network, message: 'http 503: down')),
      t.error_something_went_wrong,
    );
    for (final locale in AppLocalizations.supportedLocales) {
      final copy = lookupAppLocalizations(locale);
      for (final text in [copy.error_something_went_wrong, copy.error_server_timeout]) {
        expect(text.toLowerCase(), isNot(contains('servidor')), reason: '$locale');
        expect(text.toLowerCase(), isNot(contains('server')), reason: '$locale');
        expect(text, isNot(contains('API')), reason: '$locale');
      }
    }
  });

  testWidgets('the fixed Portuguese text of a UserFriendlyException is never shown', (tester) async {
    await pump(tester);
    expect(
      humanizeError(ctx, UserFriendlyException(userMessage: 'Saldo insuficiente')),
      t.error_something_went_wrong,
    );
    expect(
      humanizeError(
        ctx,
        UserFriendlyException(
          userMessage: 'Servidor temporariamente indisponível. Tente novamente.',
          originalError: const SocketException('x'),
        ),
      ),
      t.error_no_internet,
    );
  });

  testWidgets('a timeout says that it took too long, not that the '
      'connection is lost', (tester) async {
    await pump(tester);
    expect(
      humanizeError(
        ctx,
        const CoreError(kind: CoreErrorKind.timeout, message: 'timeout: x'),
      ),
      t.error_server_timeout,
    );
    expect(
      humanizeError(
        ctx,
        DioException(
          requestOptions: RequestOptions(path: '/'),
          type: DioExceptionType.receiveTimeout,
        ),
      ),
      t.error_server_timeout,
    );
    expect(t.error_server_timeout, 'The operation took too long to answer.');
    expect(
      humanizeError(
        ctx,
        const CoreError(kind: CoreErrorKind.network, message: 'network: x'),
      ),
      isNot(t.error_server_timeout),
    );
  });

  // A string can be a core message or a Portuguese `Left` literal: it is
  // never shown, whatever it looks like.
  testWidgets('never shows a string', (tester) async {
    await pump(tester);
    expect(humanizeError(ctx, 'Limite diário atingido'), t.error_something_went_wrong);
    expect(
      humanizeError(ctx, 'FormatException: Unexpected character'),
      t.error_something_went_wrong,
    );
  });
}
