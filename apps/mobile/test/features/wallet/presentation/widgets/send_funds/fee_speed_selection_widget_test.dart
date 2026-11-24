import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/features/settings/presentation/providers/advanced_settings_provider.dart';
import 'package:mooze_mobile/features/wallet/data/services/bitcoin_fee_service.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/features/wallet/domain/interfaces/fee_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/models/bitcoin_fee_estimate.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/bitcoin_fee_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_network_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/custom_fee_rate_option.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/send_funds/fee_speed_selection_widget.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/shared/user/providers/user_service_provider.dart';
import 'package:mooze_mobile/shared/widgets/glass/glass_slider.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

import '../../../../swap/presentation/fixed_fee_provider.dart';

void main() {
  final t = lookupAppLocalizations(const Locale('pt'));

  /// The speed choice of a BTC send on the Bitcoin network, with the custom
  /// fee setting at [customFee]. The rates come from [source], or else from
  /// [fees].
  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required bool customFee,
    FixedFeeProvider? fees,
    FeeProvider? source,
  }) async {
    SharedPreferences.setMockInitialValues({
      SendCustomFeeEnabledNotifier.key: customFee,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          selectedAssetProvider.overrideWith((ref) => Asset.btc),
          selectedNetworkProvider.overrideWithValue(PaymentNetwork.bitcoin),
          bitcoinFeeServiceProvider.overrideWithValue(
            source == null
                ? (fees ?? FixedFeeProvider()).service
                : BitcoinFeeService(providers: [source]),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: FeeSpeedSelectionWidget(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(FeeSpeedSelectionWidget)),
    );
  }

  FeeSpeed? selectedSpeed(WidgetTester tester) => tester
      .widget<FeeSpeedSelector>(find.byType(FeeSpeedSelector))
      .selectedSpeed;

  testWidgets('without the setting, only the speeds show', (tester) async {
    await pump(tester, customFee: false);

    expect(find.byType(FeeSpeedSelector), findsOneWidget);
    expect(find.byType(CustomFeeRateOption), findsNothing);
  });

  testWidgets('with the setting, a custom rate replaces the selected speed, '
      'and a speed clears it', (tester) async {
    final container = await pump(tester, customFee: true);
    expect(selectedSpeed(tester), FeeSpeed.medium);

    await tester.tap(find.text(t.wallet_fee_custom));
    await tester.pumpAndSettle();

    expect(container.read(customFeeRateProvider), 5);
    expect(selectedSpeed(tester), isNull);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 5);

    await tester.tap(find.byTooltip(t.wallet_fee_custom_increase));
    await tester.pumpAndSettle();
    expect(await container.read(bitcoinSendFeeRateProvider.future), 6);

    await tester.tap(find.text(t.wallet_fee_fast));
    await tester.pumpAndSettle();

    expect(container.read(customFeeRateProvider), isNull);
    expect(container.read(feeSpeedProvider), FeeSpeed.fast);
    expect(selectedSpeed(tester), FeeSpeed.fast);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 9);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('the lens leaves the speeds for a custom rate, and comes back '
      'with a speed', (tester) async {
    await pump(tester, customFee: true);
    double speedLens() => tester
        .widget<Opacity>(
          find.ancestor(
            of: find.descendant(
              of: find.byType(FeeSpeedSelector),
              matching: find.byType(GlassLens),
            ),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    expect(speedLens(), 1);

    await tester.tap(find.text(t.wallet_fee_custom));
    await tester.pumpAndSettle();
    expect(speedLens(), 0);

    await tester.tap(find.text(t.wallet_fee_normal));
    await tester.pumpAndSettle();
    expect(speedLens(), 1);
  });

  testWidgets('while the rates load, the skeleton has the height of the '
      'speeds', (tester) async {
    final rates = Completer<BitcoinFeeEstimate?>();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          selectedAssetProvider.overrideWith((ref) => Asset.btc),
          selectedNetworkProvider.overrideWithValue(PaymentNetwork.bitcoin),
          bitcoinFeeServiceProvider.overrideWithValue(
            BitcoinFeeService(providers: [_Pending(rates.future)]),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          // A scroll view, as the send form.
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: FeeSpeedSelectionWidget(),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final loading = tester.getSize(find.byType(FeeSpeedSelectionWidget));

    rates.complete(fixedBitcoinFees());
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(FeeSpeedSelectionWidget)), loading);
  });

  testWidgets('the speeds on screen are the rates the send uses: one '
      'fetch for both', (tester) async {
    final fees = FixedFeeProvider();
    final container = await pump(tester, customFee: false, fees: fees);

    await tester.tap(find.text(t.wallet_fee_fast));
    await tester.pumpAndSettle();

    expect(await container.read(bitcoinSendFeeRateProvider.future), 9);
    expect(fees.fetches, 1);
  });

  testWidgets('with no fee source, the choice says the send waits for a '
      'rate, and a tap asks again', (tester) async {
    final source = _Flaky();
    SharedPreferences.setMockInitialValues({
      SendCustomFeeEnabledNotifier.key: true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          selectedAssetProvider.overrideWith((ref) => Asset.btc),
          selectedNetworkProvider.overrideWithValue(PaymentNetwork.bitcoin),
          bitcoinFeeServiceProvider.overrideWithValue(
            BitcoinFeeService(providers: [source]),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('pt'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Theme(data: AppTheme.darkTheme(context), child: child!),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(20),
              child: FeeSpeedSelectionWidget(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(FeeSpeedSelectionWidget)),
    );

    // No speed and no rate to pick: nothing on screen stands for a rate.
    expect(find.text(t.wallet_fee_unavailable_title), findsOneWidget);
    expect(find.byType(FeeSpeedSelector), findsNothing);
    expect(find.byType(CustomFeeRateOption), findsNothing);
    await expectLater(
      container.read(bitcoinSendFeeRateProvider.future),
      throwsA(isA<BitcoinFeeUnavailable>()),
    );
    expect(source.fetches, 1);

    source.up = true;
    await tester.tap(find.text(t.common_retry));
    await tester.pumpAndSettle();

    expect(source.fetches, 2);
    expect(find.text(t.wallet_fee_unavailable_title), findsNothing);
    expect(selectedSpeed(tester), FeeSpeed.medium);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 5);
  });

  String field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('with no fee source, the custom rate is typed by hand: an '
      'empty field and a warning, next to the notice', (tester) async {
    await pump(tester, customFee: true, source: _Flaky());

    expect(find.text(t.wallet_fee_unavailable_title), findsOneWidget);
    expect(find.text(t.wallet_fee_unavailable_body_manual), findsOneWidget);
    expect(find.text(t.common_retry), findsOneWidget);
    expect(find.byType(ManualFeeRateOption), findsOneWidget);
    expect(find.text(t.wallet_fee_manual_warning), findsOneWidget);
    // Nothing to start from or compare with: no speed, no rate, no slider.
    expect(find.byType(FeeSpeedSelector), findsNothing);
    expect(find.byType(CustomFeeRateOption), findsNothing);
    expect(find.byType(GlassSlider), findsNothing);
    expect(field(tester), isEmpty);
  });

  testWidgets('without the custom fee setting, no fee source still offers '
      'the rate typed by hand, with its warning: the send is never blocked '
      'by the setting alone', (tester) async {
    final container = await pump(tester, customFee: false, source: _Flaky());

    expect(find.text(t.wallet_fee_unavailable_title), findsOneWidget);
    expect(find.text(t.wallet_fee_unavailable_body_manual), findsOneWidget);
    expect(find.byType(ManualFeeRateOption), findsOneWidget);
    expect(find.text(t.wallet_fee_manual_warning), findsOneWidget);
    expect(find.byType(CustomFeeRateOption), findsNothing);
    expect(field(tester), isEmpty);
    await expectLater(
      container.read(bitcoinSendFeeRateProvider.future),
      throwsA(isA<BitcoinFeeUnavailable>()),
    );

    await tester.enterText(find.byType(TextField), '2,5');
    await tester.pumpAndSettle();

    expect(container.read(customFeeRateProvider), 2.5);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 2.5);
  });

  testWidgets('without the setting, a rate typed by hand shows with the '
      'speeds when the sources answer again, until a speed is picked; then '
      'only the speeds show, as the setting says', (tester) async {
    final source = _Flaky();
    final container = await pump(tester, customFee: false, source: source);
    await tester.enterText(find.byType(TextField), '3');
    await tester.pumpAndSettle();

    source.up = true;
    await tester.tap(find.text(t.common_retry));
    await tester.pumpAndSettle();

    // The rate of the send is on screen, where it can change.
    expect(find.text(t.wallet_fee_unavailable_title), findsNothing);
    expect(selectedSpeed(tester), isNull);
    expect(
      tester.widget<CustomFeeRateOption>(find.byType(CustomFeeRateOption)).rate,
      3,
    );
    expect(await container.read(bitcoinSendFeeRateProvider.future), 3);

    await tester.tap(find.text(t.wallet_fee_fast));
    await tester.pumpAndSettle();
    expect(container.read(customFeeRateProvider), isNull);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 9);
    expect(find.byType(CustomFeeRateOption), findsNothing);
    expect(selectedSpeed(tester), FeeSpeed.fast);
  });

  testWidgets('a rate typed by hand is the rate of the send, and stays the '
      'custom rate when the sources answer again', (tester) async {
    final source = _Flaky();
    final container = await pump(tester, customFee: true, source: source);
    await expectLater(
      container.read(bitcoinSendFeeRateProvider.future),
      throwsA(isA<BitcoinFeeUnavailable>()),
    );

    await tester.enterText(find.byType(TextField), '3');
    await tester.pumpAndSettle();

    expect(container.read(customFeeRateProvider), 3);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 3);
    expect(find.text(t.wallet_fee_unavailable_title), findsOneWidget);

    // A retry that takes a while and fails again: the field leaves while
    // the rates load, and comes back with the rate.
    source.delay = const Duration(seconds: 2);
    await tester.tap(find.text(t.common_retry));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ManualFeeRateOption), findsNothing);
    await tester.pumpAndSettle();
    expect(source.fetches, 2);
    expect(find.byType(ManualFeeRateOption), findsOneWidget);
    expect(field(tester), '3');
    expect(await container.read(bitcoinSendFeeRateProvider.future), 3);

    source.up = true;
    await tester.tap(find.text(t.common_retry));
    await tester.pumpAndSettle();

    // The speeds and the editor are back, with the rate as the custom rate.
    expect(source.fetches, 3);
    expect(find.text(t.wallet_fee_unavailable_title), findsNothing);
    expect(find.byType(ManualFeeRateOption), findsNothing);
    expect(selectedSpeed(tester), isNull);
    expect(
      tester.widget<CustomFeeRateOption>(find.byType(CustomFeeRateOption)).rate,
      3,
    );
    expect(field(tester), '3');
    expect(find.byType(GlassSlider), findsOneWidget);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 3);

    // Until the user picks a speed.
    await tester.tap(find.text(t.wallet_fee_fast));
    await tester.pumpAndSettle();
    expect(container.read(customFeeRateProvider), isNull);
    expect(await container.read(bitcoinSendFeeRateProvider.future), 9);
  });

  testWidgets('a closed custom row opens again on a new selection', (
    tester,
  ) async {
    await pump(tester, customFee: true);
    await tester.tap(find.text(t.wallet_fee_custom));
    await tester.pumpAndSettle();
    // The chevron closes it.
    await tester.tap(find.text(t.wallet_fee_custom));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text(t.wallet_fee_fast));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.wallet_fee_custom));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
  });
}

/// A fee source that is down until [up], and counts the fetches.
class _Flaky implements FeeProvider {
  bool up = false;
  int fetches = 0;

  /// How long a fetch takes.
  Duration delay = Duration.zero;

  @override
  String get providerName => 'flaky';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() async {
    fetches++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return up ? fixedBitcoinFees() : null;
  }
}

/// A fee source whose rates arrive with [rates].
class _Pending implements FeeProvider {
  _Pending(this.rates);

  final Future<BitcoinFeeEstimate?> rates;

  @override
  String get providerName => 'pending';

  @override
  Future<BitcoinFeeEstimate?> fetchFeeEstimate() => rates;
}
