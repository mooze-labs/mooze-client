import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';

/// The deposit amount in cents, as typed: the charge asks for exactly
/// these cents.
final depositAmountProvider = StateProvider<int>((ref) => 0);

/// Cents of [text], the amount field as `FiatInputFormatter` writes it
/// (`1.234,56`), or 0 for a text that is not an amount.
///
/// The digits become cents with no `double` in between: `64,35` is 6435,
/// never 6434.
int depositCentsFromInput(String text) =>
    MoneyParser.tryParseCents(text, locale: MoneyLocale.ptBr) ?? 0;
