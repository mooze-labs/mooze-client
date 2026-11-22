import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/swap_controller.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

void main() {
  test('a refused swap offer gets its own code, and keeps its reason', () {
    final error = swapExecutionError('swap offer rejected: receive_too_low');
    expect(error.code, SwapErrorCode.psetRejected);
    expect(error.rawMessage, 'swap offer rejected: receive_too_low');
  });

  test('any other failure stays an upstream error', () {
    for (final message in [
      'submission outcome unknown on Liquid: network: closed',
      'protocol: quote expired',
      'the swap offer rejected nothing',
    ]) {
      expect(swapExecutionError(message).code, SwapErrorCode.upstream);
    }
  });

  testWidgets('the refusal reads as nothing signed, in every language', (
    tester,
  ) async {
    final messages = <String, String>{};
    for (final locale in AppLocalizations.supportedLocales) {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              messages[locale.toLanguageTag()] = swapExecutionError(
                'swap offer rejected: send_too_high',
              ).localize(context);
              return const SizedBox();
            },
          ),
        ),
      );
    }
    expect(
      messages['en'],
      "The swap offer didn't match the quote. Nothing was signed.",
    );
    expect(
      messages.values.toSet(),
      hasLength(AppLocalizations.supportedLocales.length),
    );
    expect(messages.values.any((m) => m.contains('send_too_high')), isFalse);
  });
}
