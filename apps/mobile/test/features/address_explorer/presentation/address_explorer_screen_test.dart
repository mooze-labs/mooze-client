import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/screens/address_explorer_screen.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/widgets/address_details_sheet.dart';
import 'package:mooze_mobile/features/address_explorer/presentation/widgets/address_tile.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';

import '../../../support/fake_mooze_core.dart';
import '../../../support/pump_app.dart';

final _t = lookupAppLocalizations(const Locale('pt'));

/// A valid Bitcoin address, so a search asks the wallet for it.
const _change4 = 'bc1q8c6fshw2dlwun7ekn9qwf37cu2rn755upcp6el';

String _address(KeychainDto keychain, int index) =>
    keychain == KeychainDto.internal && index == 4
    ? _change4
    : '${keychain.name}-$index';

DerivedAddressDto _derived(KeychainDto keychain, int index, {bool? used}) =>
    DerivedAddressDto(
      keychain: keychain,
      index: index,
      address: _address(keychain, index),
      scriptHex: 's-${_address(keychain, index)}',
      used: used ?? false,
    );

WalletUtxoDto _utxo(KeychainDto keychain, int index) => WalletUtxoDto(
  txid: 'ab' * 32,
  vout: 0,
  address: _address(keychain, index),
  scriptHex: 's-${_address(keychain, index)}',
  keychain: keychain,
  index: index,
  amountSat: BigInt.from(1500),
);

void main() {
  // The wallet was paid at receive addresses up to 119, where the money is,
  // and holds the change of a send.
  Future<TestApp> open(WidgetTester tester) async {
    final core = FakeMoozeCore()
      ..answer(#bitcoinDerivedAddresses, (call) {
        final keychain = call.arg<KeychainDto>('keychain');
        final start = call.arg<int>('start');
        return [
          for (var i = start; i < start + call.arg<int>('count'); i++)
            _derived(
              keychain,
              i,
              used: i <= (keychain == KeychainDto.external_ ? 119 : 4),
            ),
        ];
      })
      ..returns(#bitcoinUnspentOutputs, [
        _utxo(KeychainDto.external_, 119),
        _utxo(KeychainDto.internal, 4),
      ])
      ..returns<AddressOwnershipDto?>(
        #bitcoinIsMine,
        const AddressOwnershipDto(keychain: KeychainDto.internal, index: 4),
      )
      ..answer(
        #liquidDerivedAddresses,
        (call) => [
          for (var i = 0; i < call.arg<int>('count'); i++)
            _derived(
              call.arg<KeychainDto>('keychain'),
              call.arg<int>('start') + i,
            ),
        ],
      )
      ..returns(#liquidUnspentOutputs, const <WalletUtxoDto>[])
      ..returns<AddressOwnershipDto?>(
        #liquidIsMine,
        const AddressOwnershipDto(keychain: KeychainDto.internal, index: 2),
      );
    final app = await pumpApp(
      tester,
      home: const AddressExplorerScreen(),
      overrides: [moozeCoreProvider.overrideWith((ref) async => core)],
    );
    await app.settle(tester);
    return app;
  }

  List<String> listed(WidgetTester tester) => [
    for (final tile in tester.widgetList<AddressTile>(
      find.byType(AddressTile, skipOffstage: false),
    ))
      tile.address.address,
  ];

  /// Taps [text], in the list or, out of its view, along [axis].
  Future<void> choose(
    WidgetTester tester,
    TestApp app,
    String text, {
    Axis axis = Axis.vertical,
  }) async {
    final list = find.byWidgetPredicate(
      (w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == axis,
    );
    await tester.scrollUntilVisible(
      find.text(text),
      axis == Axis.vertical ? 500 : 100,
      scrollable: list.last,
    );
    await tester.pump();
    await tester.tap(find.text(text));
    await app.settle(tester);
  }

  Future<void> filterFunded(WidgetTester tester, TestApp app) => choose(
    tester,
    app,
    _t.address_explorer_filter_with_utxos,
    axis: Axis.horizontal,
  );

  testWidgets('lists the receive addresses by page, to the end', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text(_t.address_explorer_summary_addresses(170)), findsOne);
    expect(
      find.text(_t.address_explorer_summary_status(120, 50)),
      findsOneWidget,
    );
    expect(listed(tester), [for (var i = 0; i < 50; i++) 'external_-$i']);

    for (final count in [100, 150]) {
      await choose(tester, app, _t.address_explorer_load_more(50));
      expect(listed(tester), hasLength(count));
    }
    await choose(tester, app, _t.address_explorer_load_more(20));
    expect(listed(tester), hasLength(170));
    expect(
      find.byIcon(Icons.keyboard_arrow_down_rounded, skipOffstage: false),
      findsNothing,
    );
    await app.close(tester);
  });

  testWidgets('a filter finds the money past the first page', (tester) async {
    final app = await open(tester);
    await filterFunded(tester, app);
    expect(listed(tester), ['external_-119']);
    await app.close(tester);
  });

  testWidgets('the change is listed apart, under the same filter', (
    tester,
  ) async {
    final app = await open(tester);
    await filterFunded(tester, app);
    await tester.tap(find.text(_t.address_explorer_kind_change));
    await app.settle(tester);
    expect(listed(tester), [_change4]);
    await tester.tap(find.text(_t.address_explorer_kind_receive));
    await app.settle(tester);
    expect(listed(tester), ['external_-119']);
    await app.close(tester);
  });

  testWidgets('a change address found by search says its place, opens its '
      'details and shows in the list', (tester) async {
    final app = await open(tester);
    await tester.enterText(find.byType(TextField), _change4);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await app.settle(tester);

    const place = 'On-chain · Troco · índice 4';
    expect(find.text(place), findsOneWidget);
    expect(listed(tester).take(5).last, _change4);

    await tester.tap(find.text(place));
    await app.settle(tester);
    final sheet = tester.widget<AddressDetailsSheet>(
      find.byType(AddressDetailsSheet),
    );
    expect(sheet.address.address, _change4);
    expect(sheet.address.kind, AddressKind.change);
    expect(sheet.address.utxos, hasLength(1));
    expect(find.text(place), findsNWidgets(2));
    await app.close(tester);
  });

  testWidgets('a Liquid change address found from the other tab shows in '
      'its list', (tester) async {
    final app = await open(tester);
    await tester.enterText(
      find.byType(TextField),
      'lq1qqf8er278e6nyvuwtgf39e6ewvdcnjupn9a86rzpx655y5lhkt0walu3djf9cklkxd3'
      'ryld97hu8h3xepw7sh2rlu7q45dcew5',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await app.settle(tester);

    expect(find.text('Liquid · Troco · índice 2'), findsOneWidget);
    expect(listed(tester).first, 'internal-0');
    await app.close(tester);
  });
}
