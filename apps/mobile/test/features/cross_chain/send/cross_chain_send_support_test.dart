import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_network.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/screens/send/cross_chain_send_scan_screen.dart';
import 'package:mooze_mobile/features/cross_chain/presentation/widgets/send/cross_chain_send_format.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';

import '../support/fake_cross_chain.dart';

void main() {
  group('addressFromScan', () {
    test('a plain address comes back as it was read', () {
      expect(addressFromScan(tronAddress), tronAddress);
      expect(addressFromScan(solanaAddress), solanaAddress);
    });

    test('spaces are kept, for the form to show them', () {
      expect(addressFromScan(' $tronAddress\n'), ' $tronAddress\n');
    });

    test('a payment URI gives its address and drops its amount', () {
      expect(addressFromScan('solana:$solanaAddress?amount=10'), solanaAddress);
      expect(addressFromScan('tron:$tronAddress'), tronAddress);
      expect(
        addressFromScan(
          'ethereum:0xdAC17F958D2ee523a2206206994597C13D831ec7@1?value=1',
        ),
        '0xdAC17F958D2ee523a2206206994597C13D831ec7',
      );
      expect(
        addressFromScan(
          'ton://transfer/UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG'
          '?amount=1',
        ),
        'UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG',
      );
    });

    test('another scheme is left to the address check', () {
      expect(
        addressFromScan('liquidnetwork:$liquidAddress'),
        'liquidnetwork:$liquidAddress',
      );
      expect(addressFromScan('bitcoin:bc1qxyz'), 'bitcoin:bc1qxyz');
    });
  });

  group('the analytics of a cross-chain send', () {
    test('keep only the network, the coin and a closed error code', () {
      for (final name in [
        'cross_chain_send_started',
        'cross_chain_send_submission_succeeded',
      ]) {
        expect(
          sanitizeEvent(name, {
            'network': 'tron',
            'coin': 'usdt',
            'address': tronAddress,
            'amount': 100,
            'quote_id': 'q-1',
          })?.properties,
          {'network': 'tron', 'coin': 'usdt'},
          reason: name,
        );
        expect(
          sanitizeEvent(name, {'network': 'base', 'coin': 'usdc'})?.properties,
          {'network': 'base', 'coin': 'usdc'},
          reason: name,
        );
      }
      expect(
        sanitizeEvent('cross_chain_send_failed', {
          'network': 'stellar',
          'coin': 'usdc',
          'error_code': 'outcome_unknown',
          'transfer_id': 'x',
        })?.properties,
        {'network': 'stellar', 'coin': 'usdc', 'error_code': 'outcome_unknown'},
      );
    });

    test('drop a coin that is not USDT or USDC', () {
      expect(
        sanitizeEvent('cross_chain_send_started', {
          'network': 'tron',
          'coin': 'btc',
        })?.properties,
        {'network': 'tron'},
      );
    });

    test('count the form and the review as the send screens', () {
      expect(screenForPath('/cross-chain/send'), 'send');
      expect(screenForPath('/cross-chain/send/review'), 'send_review');
      expect(screenForPath('/cross-chain/send/scan'), isNull);
      expect(screenForPath('/cross-chain/send/result'), isNull);
    });

    test('drop an unknown network or error code', () {
      expect(
        sanitizeEvent('cross_chain_send_started', {'network': tronAddress}),
        isNull,
      );
      expect(
        sanitizeEvent('cross_chain_send_failed', {
          'network': 'tron',
          'error_code': 'sideshift provider_rejected: 503',
        }),
        isNull,
      );
      expect(
        sanitizeEvent('cross_chain_send_failed', {'network': 'tron'}),
        isNull,
      );
    });
  });

  group('the texts of a send', () {
    final t = lookupAppLocalizations(const Locale('pt'));

    test('the coins read as one choice', () {
      expect(coinsText(t, const [CrossChainCoin.usdt]), 'USDT');
      expect(
        coinsText(t, const [CrossChainCoin.usdt, CrossChainCoin.usdc]),
        'USDT ou USDC',
      );
    });

    test('the networks are named once, the rest counted', () {
      const usdcSolanaInfo = CrossChainNetworkInfo(
        network: CrossChainNetwork.solana,
        coin: CrossChainCoin.usdc,
        displayName: 'Solana',
      );
      expect(
        networkNamesText(t, const [tronInfo, solanaInfo, usdcSolanaInfo]),
        'TRON, Solana',
      );
      expect(
        networkNamesText(t, const [
          tronInfo,
          solanaInfo,
          tonInfo,
          usdcBaseInfo,
        ]),
        'TRON, Solana, TON, Base',
      );
      expect(
        networkNamesText(t, const [
          tronInfo,
          solanaInfo,
          tonInfo,
          usdcBaseInfo,
          usdcStellarInfo,
        ]),
        'TRON, Solana, TON e mais 2 redes',
      );
    });

    test('a route names its coin and its network', () {
      expect(routeLabel(t, tronInfo), 'USDT na TRON (TRC-20)');
      expect(routeLabel(t, usdcBaseInfo), 'USDC na Base');
      expect(formatCoinDecimal(t, '96.2', CrossChainCoin.usdc), '96,2 USDC');
    });

    test('Ethereum takes longer; TON, Stellar and Solana are fast', () {
      expect(crossChainSendMinutes(CrossChainNetwork.ethereum), (10, 45));
      for (final fast in [
        CrossChainNetwork.tron,
        CrossChainNetwork.solana,
        CrossChainNetwork.ton,
        CrossChainNetwork.stellar,
      ]) {
        expect(crossChainSendMinutes(fast), (5, 20), reason: fast.name);
      }
      for (final evm in [
        CrossChainNetwork.base,
        CrossChainNetwork.bsc,
        CrossChainNetwork.polygon,
        CrossChainNetwork.arbitrum,
        CrossChainNetwork.optimism,
        CrossChainNetwork.avalanche,
      ]) {
        expect(crossChainSendMinutes(evm), (5, 30), reason: evm.name);
      }
    });
  });
}
