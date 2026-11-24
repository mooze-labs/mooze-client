import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/formatters/money_parser.dart';
import 'package:mooze_mobile/shared/prices/models/price_service_config.dart';
import 'package:mooze_mobile/shared/prices/store/price_quote.dart';
import 'package:mooze_mobile/utils/transaction_formatters.dart';

typedef F = TransactionValueFormatter;

const pt = MoneyLocale.ptBr;
const en = MoneyLocale.en;

Transaction _tx(
  TransactionType type, {
  Asset asset = Asset.btc,
  int amount = 1234,
  TransactionStatus status = TransactionStatus.confirmed,
  Asset? from,
  Asset? to,
  int? sent,
  int? received,
}) => Transaction(
  id: 'tx',
  amount: BigInt.from(amount),
  blockchain: asset == Asset.btc ? Blockchain.bitcoin : Blockchain.liquid,
  asset: asset,
  type: type,
  status: status,
  createdAt: DateTime(2026, 11, 24),
  fromAsset: from,
  toAsset: to,
  sentAmount: sent == null ? null : BigInt.from(sent),
  receivedAmount: received == null ? null : BigInt.from(received),
);

/// A swap of [from] into [to] with both sides known.
Transaction _swap(
  Asset from,
  Asset to, {
  TransactionStatus status = TransactionStatus.confirmed,
}) => _tx(
  TransactionType.swap,
  asset: to,
  status: status,
  from: from,
  to: to,
  sent: 100000,
  received: 99000,
);

PriceQuote _quote(Asset asset, double price) => PriceQuote(
  asset: asset,
  currency: Currency.brl,
  price: price,
  fetchedAt: DateTime(2026, 11, 24),
);

BigInt _units(int n) => BigInt.from(n);

void main() {
  group('the sign of each kind of transaction', () {
    final cases = <String, (Transaction, AmountDirection)>{
      'receive': (_tx(TransactionType.receive), AmountDirection.incoming),
      'pending receive': (
        _tx(TransactionType.receive, status: TransactionStatus.pending),
        AmountDirection.incoming,
      ),
      'send': (_tx(TransactionType.send), AmountDirection.outgoing),
      // Struck through on screen, still the money that would have left.
      'replaced send': (
        _tx(TransactionType.send, status: TransactionStatus.replaced),
        AmountDirection.outgoing,
      ),
      'swap that settled': (
        _swap(Asset.lbtc, Asset.usdt),
        AmountDirection.incoming,
      ),
      'swap still settling': (
        _swap(Asset.depix, Asset.lbtc, status: TransactionStatus.pending),
        AmountDirection.incoming,
      ),
      'peg in': (_swap(Asset.btc, Asset.lbtc), AmountDirection.incoming),
      'peg out': (_swap(Asset.lbtc, Asset.btc), AmountDirection.incoming),
      'swap that gave the coins back': (
        _swap(Asset.btc, Asset.btc),
        AmountDirection.neutral,
      ),
      'refundable swap': (
        _swap(Asset.btc, Asset.lbtc, status: TransactionStatus.refundable),
        AmountDirection.neutral,
      ),
      'failed swap': (
        _swap(Asset.btc, Asset.lbtc, status: TransactionStatus.failed),
        AmountDirection.neutral,
      ),
      'swap with a side unknown': (
        _tx(TransactionType.swap, from: Asset.lbtc),
        AmountDirection.neutral,
      ),
      'network swap': (
        _tx(
          TransactionType.submarine,
          from: Asset.btc,
          to: Asset.lbtc,
          sent: 10,
          received: 9,
        ),
        AmountDirection.incoming,
      ),
      'redeposit': (_tx(TransactionType.redeposit), AmountDirection.neutral),
      'Liquid redeposit of USDt': (
        _tx(TransactionType.redeposit, asset: Asset.usdt, amount: 100000000),
        AmountDirection.neutral,
      ),
      'unknown': (_tx(TransactionType.unknown), AmountDirection.neutral),
    };

    for (final MapEntry(key: name, value: (tx, expected)) in cases.entries) {
      test(name, () {
        expect(F.direction(tx), expected);
        expect(F.sign(tx), switch (expected) {
          AmountDirection.incoming => '+',
          AmountDirection.outgoing => '-',
          AmountDirection.neutral => '',
        });
      });
    }

    test('every type has a rule', () {
      for (final type in TransactionType.values) {
        expect(() => F.direction(_tx(type)), returnsNormally, reason: '$type');
      }
    });

    test('the details write the minus sign', () {
      expect(F.sign(_tx(TransactionType.send), minus: '−'), '−');
      expect(F.sign(_tx(TransactionType.receive), minus: '−'), '+');
    });
  });

  group('the amount of a list row', () {
    String row(Transaction tx, [MoneyLocale locale = pt]) =>
        F.formatTransactionValue(transaction: tx, locale: locale);

    test('BTC-like assets read in sats, grouped the locale way', () {
      final receive = _tx(TransactionType.receive, amount: 1234567);
      expect(row(receive), '+1.234.567 sats');
      expect(row(receive, en), '+1,234,567 sats');
      expect(
        row(_tx(TransactionType.send, asset: Asset.lbtc, amount: 1)),
        '-1 sat',
      );
    });

    test('stablecoins are cut to the cent, never rounded up', () {
      // 10.999 USDt.
      final send = _tx(
        TransactionType.send,
        asset: Asset.usdt,
        amount: 1099900000,
      );
      expect(row(send), r'-$ 10,99');
      expect(row(send, en), r'-$ 10.99');
      final depix = _tx(
        TransactionType.receive,
        asset: Asset.depix,
        amount: 500000000,
      );
      expect(row(depix), r'+R$ 5,00');
    });

    test('a stablecoin amount below one cent shows its own digits', () {
      final dust = _tx(
        TransactionType.receive,
        asset: Asset.usdt,
        amount: 500000,
      );
      expect(row(dust), r'+$ 0,005');
      final one = _tx(TransactionType.receive, asset: Asset.depix, amount: 1);
      expect(row(one), r'+R$ 0,00000001');
    });

    test('an internal move has no sign', () {
      expect(row(_tx(TransactionType.redeposit, amount: 500)), '500 sats');
      final usdt = _tx(
        TransactionType.redeposit,
        asset: Asset.usdt,
        amount: 10000000000,
      );
      expect(row(usdt), r'$ 100,00');
    });

    test('a negative amount reads as its size', () {
      expect(row(_tx(TransactionType.send, amount: -10)), '-10 sats');
    });
  });

  group('the digits of the details', () {
    test('BTC in coins: exact, up to 8 decimals, at least 2', () {
      expect(F.coin(_units(12345), pt), '0,00012345');
      expect(F.coin(_units(12345), en), '0.00012345');
      expect(F.coin(_units(1), pt), '0,00000001');
      expect(F.coin(_units(999999), pt), '0,00999999');
      expect(F.coin(_units(1000000), pt), '0,01');
      expect(F.coin(_units(150000000), pt), '1,50');
      expect(F.coin(_units(2100000000000000), pt), '21.000.000,00');
      expect(F.coin(_units(2100000000000000), en), '21,000,000.00');
    });

    test('sats are whole and grouped', () {
      expect(F.sats(_units(0), pt), '0');
      expect(F.sats(_units(4080401), pt), '4.080.401');
      expect(F.sats(_units(4080401), en), '4,080,401');
    });

    test('stablecoins are exact', () {
      expect(F.exactToken(Asset.usdt, _units(1099900000), pt), '10,999');
      expect(F.exactToken(Asset.usdt, _units(1234567891), en), '12.34567891');
      expect(F.exactToken(Asset.depix, _units(50000000), pt), '0,50');
      expect(F.exactToken(Asset.depix, _units(500000), pt), '0,005');
      expect(F.detailAmount(Asset.usdt, _units(1099900000), pt), '10,999');
      expect(
        F.detailAmount(Asset.lbtc, _units(1099900000), pt),
        '1.099.900.000',
      );
    });

    test('a list cuts stablecoins to the cent', () {
      expect(F.shortToken(Asset.usdt, _units(1099999999), pt), '10,99');
      expect(F.shortToken(Asset.usdt, _units(1000000), pt), '0,01');
      expect(F.shortToken(Asset.usdt, _units(999999), pt), '0,00999999');
      expect(F.shortToken(Asset.usdt, _units(0), pt), '0,00');
    });
  });

  group('the fiat value', () {
    String? fiat(Asset asset, int units, double price, [MoneyLocale l = pt]) =>
        F.fiat(
          units: _units(units),
          quote: _quote(asset, price),
          symbol: r'R$',
          locale: l,
        );

    test('is cut to the cent at the current price', () {
      // 0.001 BTC at R$ 500.000.
      expect(fiat(Asset.btc, 100000, 500000), r'R$ 500,00');
      expect(fiat(Asset.btc, 100000, 500000, en), r'R$ 500.00');
      // 10.999 USDt at R$ 5,00 is R$ 54,995: never R$ 55,00.
      expect(fiat(Asset.usdt, 1099900000, 5), r'R$ 54,99');
      expect(fiat(Asset.btc, 0, 500000), r'R$ 0,00');
    });

    test('below one cent reads as less than one cent', () {
      expect(fiat(Asset.btc, 1, 500000), r'< R$ 0,01');
    });

    test('no value without a usable price', () {
      expect(fiat(Asset.btc, 100000, 0), isNull);
      expect(fiat(Asset.btc, 100000, double.nan), isNull);
      expect(fiat(Asset.btc, -1, 500000), isNull);
    });
  });

  group('the labels', () {
    final languages = {
      'pt': (
        'Valor atual: R\$ 1,00',
        '3/6 confirmações',
        '6+ confirmações',
        '1/2 confirmações',
        '2+ confirmações',
      ),
      'en': (
        'Current value: R\$ 1,00',
        '3/6 confirmations',
        '6+ confirmations',
        '1/2 confirmations',
        '2+ confirmations',
      ),
      'es': (
        'Valor actual: R\$ 1,00',
        '3/6 confirmaciones',
        '6+ confirmaciones',
        '1/2 confirmaciones',
        '2+ confirmaciones',
      ),
    };
    for (final MapEntry(key: code, value: expected) in languages.entries) {
      test(code, () {
        final t = lookupAppLocalizations(Locale(code));
        expect(t.tx_detail_current_value(r'R$ 1,00'), expected.$1);
        expect(t.tx_detail_confirmations_progress(3, 6), expected.$2);
        expect(t.tx_detail_confirmations_full(6), expected.$3);
        expect(t.tx_detail_confirmations_progress(1, 2), expected.$4);
        expect(t.tx_detail_confirmations_full(2), expected.$5);
      });
    }
  });
}
