import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/support/domain/service_company.dart';
import 'package:mooze_mobile/features/support/domain/support_case.dart';
import 'package:mooze_mobile/features/support/domain/support_contact.dart';
import 'package:mooze_mobile/features/support/presentations/widgets/service_company_info.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/themes/app_text_styles.dart';

import '../../support/fake_browser.dart';
import '../../support/pump_app.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

const _deposit = SupportCase(txid: 'tx-of-the-deposit', address: 'lq1addr');

/// A peg-in already made, with all its data.
final _peg = SupportCase(
  txid: 'tx-of-the-peg',
  address: 'bc1qpeg',
  orderId: 'order-1',
  sent: 'BTC',
  received: 'L-BTC',
  date: DateTime.utc(2026, 11, 24, 13, 5),
);

void main() {
  test('each operation names the company that runs it', () {
    expect(ServiceOperation.crossChainSend.company, ServiceCompany.sideshift);
    expect(ServiceOperation.sideshiftSwap.company, ServiceCompany.sideshift);
    expect(ServiceOperation.liquidSwap.company, ServiceCompany.sideswap);
    expect(ServiceOperation.peg.company, ServiceCompany.sideswap);
  });

  group('the support contact', () {
    test('SideSwap answers by email, which opens with the peg', () {
      final contact = SupportContact.of(
        ServiceOperation.peg,
        supportCase: _peg,
      );
      expect(contact.email, 'hello@sideswap.io');
      expect(contact.url.scheme, 'mailto');
      expect(contact.url.path, 'hello@sideswap.io');
      expect(contact.url.query, isNot(contains('+')));
      expect('${contact.page}', 'https://sideswap.io/support/');
      final body = contact.url.queryParameters['body']!;
      expect(
        body,
        contains(
          'Operation: Peg, BTC for L-BTC\r\n'
          'Date: 2026-11-24 13:05 UTC\r\n'
          'Transaction: tx-of-the-peg\r\n'
          'Order ID: order-1\r\n'
          'Deposit address: bc1qpeg\r\n',
        ),
      );
    });

    test('a swap gives its quote, and what is unknown has no line', () {
      final body = SupportContact.of(
        ServiceOperation.liquidSwap,
        supportCase: const SupportCase(txid: 'swap-tx', quoteId: '8123'),
      ).url.queryParameters['body']!;
      expect(
        body,
        contains(
          'Operation: Swap\r\n'
          'Transaction: swap-tx\r\n'
          'Quote ID: 8123\r\n'
          '\r\n',
        ),
      );
      for (final absent in ['Date:', 'Order ID:', 'address:', 'null']) {
        expect(body, isNot(contains(absent)), reason: absent);
      }
    });

    test('the date is in UTC, whatever the time zone of the phone', () {
      final local = DateTime.utc(2026, 1, 2, 3, 4).toLocal();
      final body = SupportContact.of(
        ServiceOperation.liquidSwap,
        supportCase: SupportCase(txid: 'swap-tx', date: local),
      ).url.queryParameters['body']!;
      expect(body, contains('Date: 2026-01-02 03:04 UTC\r\n'));
    });

    test('with no operation made yet, SideSwap answers on its page', () {
      for (final none in [null, const SupportCase()]) {
        final contact = SupportContact.of(
          ServiceOperation.liquidSwap,
          supportCase: none,
        );
        expect('${contact.url}', 'https://sideswap.io/support/');
        expect(contact.email, isNull);
        expect(contact.page, isNull);
      }
    });

    test('SideShift answers by email, which opens with the deposit', () {
      final contact = SupportContact.of(
        ServiceOperation.crossChainSend,
        supportCase: _deposit,
      );
      expect(contact.email, 'help@sideshift.ai');
      expect(contact.url.scheme, 'mailto');
      expect(contact.url.path, 'help@sideshift.ai');
      // An email app shows a "+" as it is.
      expect(contact.url.query, isNot(contains('+')));
      final body = contact.url.queryParameters['body']!;
      expect(body, contains('Deposit transaction: tx-of-the-deposit\r\n'));
      expect(body, contains('Deposit address: lq1addr\r\n'));
    });

    test('without a deposit, the email leaves its data to fill in', () {
      final body = SupportContact.of(
        ServiceOperation.crossChainSend,
      ).url.queryParameters['body']!;
      expect(body, contains('Deposit transaction: \r\n'));
      expect(body, contains('Deposit address: \r\n'));
      expect(body, isNot(contains('null')));
    });
  });

  group('the sheet', () {
    Future<TestApp> open(
      WidgetTester tester,
      ServiceOperation operation, {
      SupportCase? supportCase,
      Locale locale = const Locale('pt'),
      Size size = const Size(390, 844),
    }) async {
      final app = await pumpApp(
        tester,
        home: Scaffold(
          appBar: AppBar(
            actions: [
              ServiceCompanyInfoButton(
                operation: operation,
                supportCase: supportCase,
              ),
            ],
          ),
        ),
        locale: locale,
        size: size,
      );
      await app.settle(tester);
      await tester.tap(find.byType(ServiceCompanyInfoButton));
      await app.settle(tester);
      return app;
    }

    Future<void> tap(WidgetTester tester, TestApp app, String label) async {
      await tester.tap(find.text(label));
      await app.settle(tester);
    }

    testWidgets('says who ran each operation and what to do on a problem', (
      tester,
    ) async {
      for (final (operation, name, step, problem) in [
        (
          ServiceOperation.crossChainSend,
          'SideShift',
          _t.company_info_send_convert_title('SideShift'),
          _t.company_info_problem_deposit('SideShift'),
        ),
        (
          ServiceOperation.sideshiftSwap,
          'SideShift',
          _t.company_info_convert_title('SideShift'),
          _t.company_info_problem_deposit('SideShift'),
        ),
        (
          ServiceOperation.liquidSwap,
          'SideSwap',
          _t.company_info_market_title('SideSwap'),
          _t.company_info_problem_txid('SideSwap'),
        ),
        (
          ServiceOperation.peg,
          'SideSwap',
          _t.company_info_convert_title('SideSwap'),
          _t.company_info_problem_txid('SideSwap'),
        ),
      ]) {
        final app = await open(tester, operation);
        expect(
          find.text(_t.company_info_title(name)),
          findsOneWidget,
          reason: '$operation',
        );
        expect(find.text(step), findsOneWidget, reason: '$operation');
        expect(find.text(problem), findsOneWidget, reason: '$operation');
        expect(find.text(_t.company_info_hint), findsOneWidget);
        await app.close(tester);
      }
    });

    testWidgets('opens the page of SideSwap outside the app', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, ServiceOperation.liquidSwap);

      await tap(tester, app, _t.company_info_contact('SideSwap'));

      expect(browser.launches, [Uri.parse('https://sideswap.io/support/')]);
      expect(browser.copies, isEmpty);
      // The sheet left before the browser came.
      expect(find.text(_t.company_info_title('SideSwap')), findsNothing);
      await app.close(tester);
    });

    testWidgets('writes to SideSwap with the peg, and says so', (tester) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, ServiceOperation.peg, supportCase: _peg);
      expect(
        find.text(_t.company_info_problem_filled('SideSwap')),
        findsOneWidget,
      );

      await tap(tester, app, _t.company_info_contact('SideSwap'));

      expect(browser.launches.single.path, 'hello@sideswap.io');
      await app.close(tester);
    });

    testWidgets('offers the page of SideSwap besides the email', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      final app = await open(tester, ServiceOperation.peg, supportCase: _peg);

      await tap(tester, app, _t.company_info_support_page);

      expect(browser.launches, [Uri.parse('https://sideswap.io/support/')]);
      await app.close(tester);
    });

    testWidgets('offers no page where there is none', (tester) async {
      for (final operation in [
        ServiceOperation.crossChainSend,
        ServiceOperation.liquidSwap,
      ]) {
        final app = await open(tester, operation);
        expect(find.text(_t.company_info_support_page), findsNothing);
        await app.close(tester);
      }
    });

    testWidgets('without an email app, opens the page of SideSwap', (
      tester,
    ) async {
      final browser = FakeBrowser(tester, opensEmail: false);
      final app = await open(tester, ServiceOperation.peg, supportCase: _peg);

      await tap(tester, app, _t.company_info_contact('SideSwap'));

      expect(browser.launches, hasLength(2));
      expect('${browser.launches.last}', 'https://sideswap.io/support/');
      expect(browser.copies, isEmpty);
      await app.close(tester);
    });

    testWidgets('writes to SideShift with the deposit, and says so', (
      tester,
    ) async {
      final browser = FakeBrowser(tester);
      final app = await open(
        tester,
        ServiceOperation.crossChainSend,
        supportCase: _deposit,
      );
      expect(
        find.text(_t.company_info_problem_filled('SideShift')),
        findsOneWidget,
      );

      await tap(tester, app, _t.company_info_contact('SideShift'));

      expect(browser.launches.single.path, 'help@sideshift.ai');
      expect(
        browser.launches.single.queryParameters['body'],
        contains('tx-of-the-deposit'),
      );
      await app.close(tester);
    });

    testWidgets('a deposit with no data asks the user for it', (tester) async {
      final app = await open(
        tester,
        ServiceOperation.crossChainSend,
        supportCase: const SupportCase(),
      );
      expect(
        find.text(_t.company_info_problem_deposit('SideShift')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('without an email app, copies the address and shows it', (
      tester,
    ) async {
      final browser = FakeBrowser(tester, opens: false);
      final app = await open(tester, ServiceOperation.sideshiftSwap);

      await tap(tester, app, _t.company_info_contact('SideShift'));

      expect(browser.copies, ['help@sideshift.ai']);
      expect(
        find.text(_t.company_info_email_copied('help@sideshift.ai')),
        findsOneWidget,
      );
      await app.close(tester);
    });

    testWidgets('without a browser, copies the link', (tester) async {
      final browser = FakeBrowser(tester, opens: false);
      final app = await open(tester, ServiceOperation.peg);

      await tap(tester, app, _t.company_info_contact('SideSwap'));

      expect(browser.copies, ['https://sideswap.io/support/']);
      expect(find.text(_t.error_open_browser_link_copied), findsOneWidget);
      await app.close(tester);
    });

    group('with the font of the app', () {
      setUpAll(() async {
        final loader = FontLoader(AppTextStyles.fontFamily);
        for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
          loader.addFont(
            rootBundle.load(
              'assets/fonts/geist-font/Geist/ttf/Geist-$weight.ttf',
            ),
          );
        }
        await loader.load();
      });

      for (final locale in AppLocalizations.supportedLocales) {
        testWidgets('fits a small phone with large text ($locale)', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          for (final operation in ServiceOperation.values) {
            final app = await open(
              tester,
              operation,
              locale: locale,
              size: const Size(320, 568),
            );
            expect(tester.takeException(), isNull, reason: '$operation');
            await app.close(tester);
          }
        });
      }
    });
  });
}
