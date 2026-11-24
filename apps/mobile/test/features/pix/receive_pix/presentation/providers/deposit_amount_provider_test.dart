import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/providers/deposit_amount_provider.dart';
import 'package:mooze_mobile/shared/formatters/fiat_input_formatter.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The text of the amount field after the user types [digits], one key at
/// a time.
String _typed(String digits) {
  final formatter = FiatInputFormatter();
  var value = TextEditingValue.empty;
  for (var i = 0; i < digits.length; i++) {
    value = formatter.formatEditUpdate(
      value,
      TextEditingValue(text: value.text + digits[i]),
    );
  }
  return value.text;
}

void main() {
  // The double path read 64,35 as 6434 cents: 64.35 * 100 is 6434.999…
  test('the amounts that a double truncates keep their cents', () {
    expect(depositCentsFromInput('64,35'), 6435);
    expect(depositCentsFromInput('20,06'), 2006);
    expect(depositCentsFromInput('19,99'), 1999);
    expect(depositCentsFromInput('0,29'), 29);
    expect(depositCentsFromInput('1.234,56'), 123456);
    expect(depositCentsFromInput('9.999,99'), 999999);
  });

  test('every amount from R\$ 0,01 to R\$ 5.000,00 typed in the field '
      'reaches the charge as the cents typed', () {
    for (var cents = 1; cents <= 500000; cents++) {
      final text = _typed('$cents');
      final parsed = depositCentsFromInput(text);
      if (parsed != cents) fail('"$text" read as $parsed, not $cents');
      // The field shows the cents back in the text the user typed.
      final shown = MoneyParser.formatCents(parsed, locale: MoneyLocale.ptBr);
      if (shown != text) fail('$cents shown as "$shown", not "$text"');
    }
  });

  test('a text that is not an amount is no amount', () {
    expect(depositCentsFromInput(''), 0);
    expect(depositCentsFromInput('0,00'), 0);
    expect(depositCentsFromInput('abc'), 0);
    expect(depositCentsFromInput('64.35'), 0);
    expect(depositCentsFromInput('1,234'), 0);
  });
}
