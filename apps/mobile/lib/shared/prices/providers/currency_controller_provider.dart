import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models.dart';
import '../settings/price_settings_repository.dart';
import '../../../features/wallet/presentation/providers/cached_data_provider.dart';
import '../../../l10n/generated/app_localizations.dart';

final currencyControllerProvider =
    StateNotifierProvider<CurrencyNotifier, Currency>((ref) {
      return CurrencyNotifier(ref);
    });

/// The symbol of the selected currency, such as R$. Widgets watch it, so
/// they rebuild when the user switches the currency. Watching
/// `currencyControllerProvider.notifier` does not rebuild them.
final currencySymbolProvider = Provider<String>((ref) {
  ref.watch(currencyControllerProvider);
  return ref.read(currencyControllerProvider.notifier).icon;
});

class CurrencyItem {
  final String icon;
  final String code;
  final String name;
  final Currency currency;

  const CurrencyItem({
    required this.icon,
    required this.code,
    required this.name,
    required this.currency,
  });
}

class CurrencyNotifier extends StateNotifier<Currency> {
  final Ref ref;

  String get icon {
    switch (state) {
      case Currency.brl:
        return 'R\$';
      case Currency.usd:
        return '\$';
    }
  }

  List<CurrencyItem> availableCurrencies(BuildContext context) {
    final t = AppLocalizations.of(context);
    return [
      CurrencyItem(
        icon: 'R\$',
        code: 'BRL',
        name: t.currency_brl_name,
        currency: Currency.brl,
      ),
      CurrencyItem(
        icon: '\$',
        code: 'USD',
        name: t.currency_usd_name,
        currency: Currency.usd,
      ),
    ];
  }

  CurrencyNotifier(this.ref) : super(Currency.brl) {
    _loadCurrency();
  }

  final _repo = PriceSettingsRepositoryImpl();

  Future<void> _loadCurrency() async {
    final result = await _repo.getPriceCurrency().run();
    result.match((err) => state = Currency.brl, (currency) => state = currency);
  }

  Future<void> setCurrency(Currency currency) async {
    if (state == currency) return;

    final previous = state;
    state = currency;

    final result = await _repo.setPriceCurrency(currency).run();
    // Left while the write ran: nothing to revert or refresh.
    if (!mounted) return;
    result.match(
      (_) {
        state = previous;
      },
      (_) {
        ref.invalidate(assetPriceHistoryCacheProvider);
      },
    );
  }

  Currency? currencyFromCode(String code) {
    switch (code.toLowerCase()) {
      case 'brl':
        return Currency.brl;
      case 'usd':
        return Currency.usd;
      default:
        return null;
    }
  }

  bool isSelected(CurrencyItem item) {
    return state == item.currency;
  }
}
