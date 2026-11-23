import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_controller_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/clean_address_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/detected_amount_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/network_detection_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_applier.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/payment_request_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/qr_validation_service.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_network_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/send_validation_controller.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// The send form a payment input leaves behind.
class _Send {
  _Send.fromJson(Map<String, dynamic> json)
    : address = json['address'] as String,
      network = NetworkType.values.byName(json['network'] as String),
      asset = Asset.values.byName(json['asset'] as String),
      amount = json['amount'] as int?;

  final String address;
  final NetworkType network;
  final Asset asset;

  /// Base units; `null` when the input asks for no amount.
  final int? amount;
}

/// One vector of `test/fixtures/payment_uri_vectors.json`.
class _Vector {
  _Vector.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String,
      input = json['input'] as String,
      hasCanonical = json.containsKey('canonical'),
      canonical = json['canonical'] as String?,
      valid = json['valid'] as bool?,
      error = switch (json['error']) {
        final String name => QrValidationErrorCode.values.byName(name),
        _ => null,
      },
      send = switch (json['send']) {
        final Map<String, dynamic> send => _Send.fromJson(send),
        _ => null,
      };

  final String name;
  final String input;
  final bool hasCanonical;
  final String? canonical;
  final bool? valid;
  final QrValidationErrorCode? error;
  final _Send? send;

  @override
  String toString() => name;
}

final List<_Vector> _vectors = [
  for (final json
      in (jsonDecode(
                File(
                  'test/fixtures/payment_uri_vectors.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)['vectors']
          as List<dynamic>)
    _Vector.fromJson(json as Map<String, dynamic>),
];

final RegExp _bech32Address = RegExp(
  '^(${[...bitcoinBech32Hrps, ...liquidBech32Hrps].join('|')})1',
);

/// The form check reads balances; these tests only look at the form state.
class _NoValidation extends SendValidationController {
  _NoValidation(super.ref);

  @override
  Future<void> validateTransaction() async {}
}

void main() {
  test('the vector file has vectors of every kind', () {
    expect(_vectors.where((v) => v.send != null), hasLength(greaterThan(10)));
    expect(_vectors.where((v) => v.valid == false), hasLength(greaterThan(5)));
    expect(
      _vectors.where((v) => v.hasCanonical && v.canonical == null),
      isNotEmpty,
    );
  });

  group('normalizePaymentInput', () {
    for (final vector in _vectors.where((v) => v.hasCanonical)) {
      test(vector.name, () {
        final result = normalizePaymentInput(vector.input);
        if (vector.canonical == null) {
          expect(result.isLeft(), isTrue, reason: '$result');
          if (vector.error != null) {
            expect(result.getLeft().toNullable(), vector.error);
          }
        } else {
          expect(result.toNullable(), vector.canonical, reason: '$result');
        }
      });
    }

    test('a canonical input is its own canonical form', () {
      for (final vector in _vectors.where((v) => v.canonical != null)) {
        expect(
          normalizePaymentInput(vector.canonical!).toNullable(),
          vector.canonical,
          reason: vector.name,
        );
      }
    });

    test('an all-uppercase address of every Bitcoin and Liquid HRP is '
        'lowercased, and one in mixed case is refused', () {
      const data = 'qqypqxpq9qcrsszg2pvxq6rs0zqg3yyc5r30d03';
      for (final hrp in [...bitcoinBech32Hrps, ...liquidBech32Hrps]) {
        final address = '${hrp}1$data';
        final upper = address.toUpperCase();
        final mixed = '${hrp.toUpperCase()}1$data';
        final code = liquidBech32Hrps.contains(hrp)
            ? QrValidationErrorCode.liquidInvalid
            : QrValidationErrorCode.bitcoinInvalid;

        expect(normalizePaymentInput(upper).toNullable(), address);
        expect(normalizePaymentInput(address).toNullable(), address);
        expect(normalizePaymentInput(mixed).getLeft().toNullable(), code);
        for (final scheme in paymentUriSchemes) {
          expect(
            normalizePaymentInput(
              '${scheme.toUpperCase()}:$upper?AMOUNT=1',
            ).toNullable(),
            '$scheme:$address?amount=1',
          );
        }
      }
    });

    test('base58 addresses, other schemes and free text keep their case', () {
      for (final text in [
        '1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa',
        '3J98t1WpEZ73CNmYviecrnyiWrnqRhWNLy',
        'VJLCzH7NXR4xbD5jMqZmLz8yGxE6SqYk3P',
        'QLFdUbou6t8h4ku6FQH4UKhDjE9NtJTKZ',
        'HxpDcbMjJgawHZYiRWtwdtoukZHyby1anT',
        'mipcBbFg9gMiCh81Kj8tqqdgoZub1ZJRfn',
        'lnbc10u1p0xlkhkpp5test',
        'LNURL1DP68GURN8GHJ7UM9WFMXJCM99E3K7MF0V9CXJ0M385EKVCENXC6R2C35XVUKXEFCV5MKVV34X5EKZD3EV56NYD3HXQURZEPEXEJXXEPNXSCRVWFNV9NXZCN9XQ6XYEFHVGCXXCMYXYMNSERXFQ5FNS',
        'lightning:LNBC1P0XL',
        'https://Example.com/Pay?Amount=1',
        'Satoshi@Example.com',
        'BC1',
        '',
      ]) {
        expect(normalizePaymentInput(text).toNullable(), text, reason: text);
      }
    });

    test('a value keeps its case and its escapes; only keys are folded', () {
      expect(
        normalizePaymentInput(
          'BITCOIN:1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa'
          '?LABEL=Caf%C3%A9&MESSAGE=Para+o+Jo%C3%A3o&Flag&AMOUNT=1',
        ).toNullable(),
        'bitcoin:1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa'
        '?label=Caf%C3%A9&message=Para+o+Jo%C3%A3o&flag&amount=1',
      );
    });
  });

  group('validation', () {
    for (final vector in _vectors.where((v) => v.valid != null)) {
      test(vector.name, () {
        final result = QrValidationService.validateQrData(vector.input);

        expect(result.isValid, vector.valid, reason: '${result.errorCode}');
        if (vector.error != null) expect(result.errorCode, vector.error);
        if (result.isValid && vector.canonical != null) {
          expect(result.cleanedData, vector.canonical);
        }
      });
    }
  });

  // A typed address reaches the form as it was typed, so each reader must
  // read the raw input as its canonical form.
  group('the readers of a raw input', () {
    for (final vector in _vectors.where((v) => v.send != null)) {
      test(vector.name, () {
        final send = vector.send!;
        final container = ProviderContainer();
        addTearDown(container.dispose);
        container.read(addressStateProvider.notifier).state = vector.input;

        expect(container.read(cleanAddressProvider), send.address);
        expect(
          NetworkDetectionService.detectNetworkType(vector.input),
          send.network,
        );
        expect(
          container.read(selectedNetworkProvider),
          send.network == NetworkType.bitcoin
              ? PaymentNetwork.bitcoin
              : PaymentNetwork.liquid,
        );
        expect(
          container.read(detectedAmountProvider).amountInSats,
          send.amount,
        );
        expect(container.read(finalAmountProvider), send.amount ?? 0);
        if (send.amount != null) {
          expect(
            AmountDetectionService.detectAmount(vector.input).asset,
            send.asset,
          );
        }
        expect(
          PaymentRequestApplier.displayAddress(vector.input),
          send.address,
        );
      });
    }

    test('a refused input has no network, asks for no asset or amount, '
        'and the form check says why', () async {
      final refused = _vectors.where((v) => v.valid == false);
      expect(refused, hasLength(greaterThan(20)));
      for (final vector in refused) {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        container.read(addressStateProvider.notifier).state = vector.input;

        expect(
          networkTypeOf(container.read(paymentRequestProvider)),
          NetworkType.unknown,
          reason: '$vector',
        );
        expect(
          NetworkDetectionService.detectNetworkType(vector.input),
          NetworkType.unknown,
          reason: '$vector',
        );
        expect(
          container.read(detectedAmountProvider).hasAmount,
          isFalse,
          reason: '$vector',
        );
        expect(
          container.read(detectedAmountProvider).asset,
          isNull,
          reason: 'never L-BTC: $vector',
        );

        // The form check refuses it too, with the reason a scan gives.
        await container
            .read(sendValidationControllerProvider.notifier)
            .validateTransaction();
        final errors = container
            .read(sendValidationControllerProvider)
            .errors
            .where((e) => e.category == SendValidationErrorCategory.address);
        expect(errors, hasLength(1), reason: '$vector');
        expect(errors.single.code, switch (vector.error) {
          QrValidationErrorCode.empty ||
          QrValidationErrorCode.unrecognized ||
          QrValidationErrorCode.bitcoinInvalid ||
          QrValidationErrorCode.liquidInvalid ||
          null => SendValidationErrorCode.addressInvalid,
          _ => SendValidationErrorCode.paymentRequestRefused,
        }, reason: '$vector');
      }
    });

    test('an address refused for its case is shown as entered', () {
      for (final vector in _vectors.where(
        (v) => v.hasCanonical && v.canonical == null,
      )) {
        expect(
          PaymentRequestApplier.displayAddress(vector.input),
          vector.input.contains(':')
              ? vector.input.split(':').last.split('?').first
              : vector.input,
          reason: 'shown as entered: $vector',
        );
      }
    });
  });

  group('the send form', () {
    late WidgetRef ref;
    late ProviderContainer container;

    /// A new send form, with providers of its own.
    Future<void> form(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sendValidationControllerProvider.overrideWith(_NoValidation.new),
          ],
          child: Consumer(
            builder: (context, widgetRef, _) {
              ref = widgetRef;
              return const SizedBox();
            },
          ),
        ),
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(Consumer)),
      );
    }

    /// Applies [input] as a scan, a paste or a link does, and checks the
    /// form pays [send].
    Future<void> expectPays(
      WidgetTester tester,
      String input,
      _Send send, {
      required String reason,
    }) async {
      await form(tester);

      final result = PaymentRequestApplier.apply(ref, input);
      await tester.pump();

      expect(result.isValid, isTrue, reason: reason);
      final destination = container.read(cleanAddressProvider);
      expect(destination, send.address, reason: reason);
      expect(
        NetworkDetectionService.detectNetworkType(destination),
        send.network,
        reason: reason,
      );
      expect(
        container.read(selectedNetworkProvider),
        send.network == NetworkType.bitcoin
            ? PaymentNetwork.bitcoin
            : PaymentNetwork.liquid,
        reason: reason,
      );
      expect(container.read(selectedAssetProvider), send.asset, reason: reason);
      expect(
        container.read(finalAmountProvider),
        send.amount ?? 0,
        reason: reason,
      );
      // The field shows the address paid, without a query, scheme or not.
      expect(
        container.read(addressControllerProvider).text,
        send.address,
        reason: reason,
      );
    }

    for (final vector in _vectors.where((v) => v.send != null)) {
      testWidgets(vector.name, (tester) async {
        await expectPays(tester, vector.input, vector.send!, reason: '$vector');
      });
    }

    testWidgets('case never changes what a bech32 request pays', (
      tester,
    ) async {
      final bech32 = _vectors.where(
        (v) => v.send != null && _bech32Address.hasMatch(v.send!.address),
      );
      expect(bech32, isNotEmpty);
      for (final vector in bech32) {
        for (final input in [
          vector.input.toUpperCase(),
          vector.input.toLowerCase(),
        ]) {
          await expectPays(tester, input, vector.send!, reason: input);
        }
      }
    });

    testWidgets('a refused request applies nothing', (tester) async {
      for (final vector in _vectors.where((v) => v.valid == false)) {
        await form(tester);
        container.read(selectedAssetProvider.notifier).state = Asset.usdt;

        final result = PaymentRequestApplier.apply(ref, vector.input);
        await tester.pump();

        expect(result.isValid, isFalse, reason: '$vector');
        if (vector.error != null) {
          expect(result.errorCode, vector.error, reason: '$vector');
        }
        expect(container.read(addressStateProvider), isEmpty);
        expect(container.read(cleanAddressProvider), isEmpty);
        expect(container.read(addressControllerProvider).text, isEmpty);
        expect(container.read(selectedAssetProvider), Asset.usdt);
        expect(container.read(finalAmountProvider), 0);
      }
    });
  });
}
