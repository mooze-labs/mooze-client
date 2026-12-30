import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/cross_chain_error_text.dart';
import 'package:mooze_mobile/features/swap/presentation/helpers/sideshift_swap_error_text.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

/// Text of the core that a failure carries for the logs. No copy may show it.
const _raw =
    'sideshift provider_rejected: http 503 TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    final t = lookupAppLocalizations(locale);

    group('${locale.languageCode}:', () {
      test('every code has its own text, never the raw message', () {
        final texts = <String>{};
        for (final code in CrossChainErrorCode.values) {
          final text = crossChainErrorText(
            t,
            CrossChainFailure(code, rawMessage: _raw),
          );
          expect(text, isNotEmpty, reason: code.name);
          expect(text, isNot(contains('503')), reason: code.name);
          expect(text, isNot(contains('TR7NH')), reason: code.name);
          expect(text, isNot(contains('sideshift ')), reason: code.name);
          texts.add(text);
        }
        // No two codes read alike.
        expect(texts.length, CrossChainErrorCode.values.length);
      });

      test('the text of a code is the text of its failure', () {
        for (final code in CrossChainErrorCode.values) {
          expect(
            crossChainErrorText(t, CrossChainFailure(code)),
            crossChainErrorCodeText(t, code),
          );
        }
      });
    });
  }

  group('the numbers of a refusal', () {
    final pt = lookupAppLocalizations(const Locale('pt'));

    test('a limit is written in USDT on a send', () {
      expect(
        crossChainErrorText(
          pt,
          const CrossChainFailure(
            CrossChainErrorCode.belowMinimum,
            limit: '24.12',
          ),
        ),
        'O mínimo para esta rede é 24,12 USDT.',
      );
      expect(
        crossChainErrorText(
          pt,
          const CrossChainFailure(
            CrossChainErrorCode.aboveMaximum,
            limit: '60000',
          ),
        ),
        'O máximo para esta rede é 60.000,00 USDT.',
      );
    });

    test('a limit of a swap is not called USDT', () {
      final text = sideshiftSwapErrorText(
        pt,
        const CrossChainFailure(
          CrossChainErrorCode.belowMinimum,
          limit: '0.00006206',
        ),
      );
      expect(text, pt.cross_chain_error_below_min);
      expect(text, isNot(contains('USDT')));
    });

    test('too many open transfers say how many and how long to wait', () {
      String text(Duration wait) => crossChainErrorText(
        pt,
        CrossChainFailure(
          CrossChainErrorCode.tooManyOpenShifts,
          maxOpen: 5,
          retryAfter: wait,
        ),
      );
      expect(text(const Duration(seconds: 541)), contains('já tem 5 '));
      expect(text(const Duration(seconds: 541)), contains('cerca de 10 min'));
      expect(text(const Duration(seconds: 1)), contains('cerca de 1 min'));
      // The app cannot cancel a transfer: no copy offers that.
      expect(text(Duration.zero), isNot(contains('ancel')));
      expect(
        pt.cross_chain_error_too_many_open_shifts,
        isNot(contains('ancel')),
      );
    });
  });

  test('an unknown outcome says nothing was paid and not to retry now', () {
    final pt = lookupAppLocalizations(const Locale('pt'));
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    const code = CrossChainErrorCode.outcomeUnknown;
    expect(crossChainErrorCodeText(pt, code), contains('Nada foi pago'));
    expect(crossChainErrorCodeText(pt, code), contains('Não tente de novo'));
    expect(crossChainErrorCodeText(en, code), contains('Nothing was paid'));
    expect(crossChainErrorCodeText(en, code), contains("Don't try again"));
    expect(crossChainErrorCodeText(es, code), contains('No se pagó nada'));
    expect(crossChainErrorCodeText(es, code), contains('No lo intentes'));
  });
}
