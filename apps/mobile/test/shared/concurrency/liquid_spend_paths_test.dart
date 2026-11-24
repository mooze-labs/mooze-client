import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/liquid_pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/pix/hub/domain/repositories/pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_peg_orchestrator.dart';
import 'package:mooze_mobile/features/swap/data/repositories/core_swap_repository.dart';
import 'package:mooze_mobile/features/swap/data/services/core_sideswap_session.dart';
import 'package:mooze_mobile/features/swap/domain/entities/peg.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/service_backed_wallet_repository.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/partially_signed_transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../support/fake_wallet.dart';

const _lq =
    'lq1qqfk0uw9vlmqlggzs7cxmw49x8ks37l87udspmpt3ssgxjrkqqlww63xvus3c5gaz89r2kd393c4fvurwxf06qj87y2kd3vsln';

/// Every way the app spends Liquid coins, each wired as in production: no
/// test hands them a lock, so each takes the process-wide one.
///
/// The fake core plays the wallet: each signing call records who held the
/// Liquid spend lock and how many signing calls ran at once.
void main() {
  late FakeWallet wallet;
  late ServiceBackedWalletRepository repository;
  late LiquidPixWithdrawalWallet pix;
  late CoreSwapRepository swaps;
  late CorePegOrchestrator pegs;

  /// The lock holder at each signing call, in order.
  late List<String?> holders;
  late int inFlight;
  late int maxInFlight;

  /// When set, the next signing call waits for it.
  Completer<void>? hold;

  /// Runs one signing call of the fake core.
  Future<T> sign<T>(T answer) async {
    holders.add(LiquidSpendCoordinator.instance.currentHolder);
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      final gate = hold;
      hold = null;
      if (gate != null) {
        await gate.future;
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      return answer;
    } finally {
      inFlight--;
    }
  }

  setUp(() async {
    holders = [];
    inFlight = 0;
    maxInFlight = 0;
    hold = null;
    wallet = await FakeWallet.connect();
    final core = wallet.core;
    for (final confirm in const [
      #liquidConfirmSend,
      #liquidConfirmPixWithdrawal,
    ]) {
      core.answer<BroadcastResultDto>(
        confirm,
        (call) => sign(
          broadcastDto(
            txid: 'tx-${call.arg<String>('draftId')}',
            destination: _lq,
            amountSat: 1000,
            chain: ChainDto.liquid,
          ),
        ),
      );
    }
    core.answer<String>(#sideswapExecuteSwap, (_) => sign('swap-tx'));
    core.answer<PegExecutionDto>(
      #pegExecute,
      (_) => sign(
        PegExecutionDto(
          order: PegOrderDto(
            orderId: 'order-1',
            direction: PegDirectionDto.pegOut,
            depositAddress: 'deposit-addr',
            payoutAddress: 'payout-addr',
            createdAtMs: BigInt.from(1700000000000),
          ),
          fundingTxId: 'peg-tx',
          outcomeUnknown: false,
        ),
      ),
    );
    core.answer<void>(#sideswapConnect, (_) {});
    core.answer<void>(#sideswapStopQuote, (_) {});
    core.answer<void>(#sideswapCloseEvents, (_) {});

    repository = ServiceBackedWalletRepository(
      liquid: wallet.liquid,
      bitcoin: wallet.bitcoin,
    );
    pix = LiquidPixWithdrawalWallet(wallet.liquid);
    final session = CoreSideswapSession(
      core: Future.value(core),
      apiKey: 'key',
    );
    swaps = CoreSwapRepository(session: session);
    pegs = CorePegOrchestrator(
      session: session,
      walletId: Future.value('wallet-1'),
    );
  });

  tearDown(() {
    swaps.dispose();
    expect(LiquidSpendCoordinator.instance.isBusy, isFalse);
  });

  /// Each spend path, by the label it holds the lock with.
  Map<String, Future<Object?> Function()> spends() => {
    'lwk:sendL2Bitcoin': () => repository
        .sendL2BitcoinPayment(
          PreparedLayer2BitcoinTransaction(
            draftId: 'l2',
            destination: _lq,
            amount: BigInt.from(1000),
            networkFees: BigInt.from(26),
            blockchain: Blockchain.liquid,
            drain: false,
          ),
        )
        .run(),
    'lwk:sendStablecoin': () => repository
        .sendStablecoinPayment(
          PreparedStablecoinTransaction(
            draftId: 'usdt',
            destination: _lq,
            asset: Asset.usdt,
            amount: 1.0,
            networkFees: BigInt.from(26),
            drain: false,
          ),
        )
        .run(),
    'lwk:sendOnchainLiquid': () => repository
        .sendOnchainBitcoinPayment(
          PreparedOnchainBitcoinTransaction(
            draftId: 'onchain',
            destination: _lq,
            amount: BigInt.from(1000),
            networkFees: BigInt.from(26),
            drain: false,
          ),
        )
        .run(),
    'pix:withdrawalFunding': () => pix.send(
      const PixFundingDraft(
        id: 'pix',
        address: _lq,
        amountSats: 4689000000,
        networkFeeSats: 26,
      ),
    ),
    'sideswap:assetSwap': () => swaps.executeSwap(11).run(),
    'sideswap:pegOutFunding': () => pegs
        .execute(direction: PegDirection.pegOut, amountSat: BigInt.from(100000))
        .run(),
  };

  for (final label in [
    'lwk:sendL2Bitcoin',
    'lwk:sendStablecoin',
    'lwk:sendOnchainLiquid',
    'pix:withdrawalFunding',
    'sideswap:assetSwap',
    'sideswap:pegOutFunding',
  ]) {
    test('$label signs while it holds the Liquid spend lock', () async {
      await spends()[label]!();

      expect(holders, [label]);
    });
  }

  test('the list covers every spend path', () {
    expect(spends(), hasLength(6));
  });

  // A send that builds and signs in one call would sign outside the lock.
  // These read the sources: a Flutter test has no reflection.
  group('no Liquid send outside the list', () {
    test('the Liquid service sends only a reviewed draft, which the lwk and '
        'pix paths sign', () {
      expect(_broadcastMethods('LiquidWalletService'), {
        'sendDraft',
        'sendPixWithdrawalDraft',
      });
    });

    test('the Liquid service signs only through the confirm of a draft', () {
      final calls = _calls(File(_liquidService).readAsStringSync());

      expect(calls.intersection(_bridgeBroadcasts()), {
        'liquidConfirmSend',
        'liquidConfirmPixWithdrawal',
      });
    });

    test('nothing else in the app calls a Liquid broadcast of the bridge', () {
      final liquid = {
        for (final member in _bridgeBroadcasts())
          if (member.startsWith('liquid')) member,
      };
      final callers = {
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              file.path != _liquidService)
            if (_calls(file.readAsStringSync()).intersection(liquid)
                case final found when found.isNotEmpty)
              file.path: found,
      };

      expect(callers, isEmpty);
    });

    test('the bridge has no Liquid send but the confirm of a draft', () {
      expect(
        _bridgeBroadcasts().where((member) => member.startsWith('liquid')),
        ['liquidConfirmPixWithdrawal', 'liquidConfirmSend'],
      );
    });
  });

  for (final (first, second) in [
    ('lwk:sendL2Bitcoin', 'pix:withdrawalFunding'),
    ('pix:withdrawalFunding', 'lwk:sendL2Bitcoin'),
    ('lwk:sendOnchainLiquid', 'pix:withdrawalFunding'),
  ]) {
    test(
      '$first and $second started together sign one after the other',
      () async {
        final gate = Completer<void>();
        hold = gate;
        // A failed check must not leave the shared lock held for the next
        // test.
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        final paths = spends();

        final a = paths[first]!();
        final b = paths[second]!();
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        // The second waits for the lock while the first is being signed.
        expect(holders, [first]);
        expect(inFlight, 1);

        gate.complete();
        await Future.wait([a, b]);

        expect(holders, [first, second]);
        expect(maxInFlight, 1);
      },
    );
  }

  test('every spend path started at once signs one at a time', () async {
    final paths = spends();

    await Future.wait([for (final spend in paths.values) spend()]);

    expect(maxInFlight, 1);
    expect(holders.toSet(), paths.keys.toSet());
    expect(holders, hasLength(paths.length));
  });
}

/// The Dart API of the bridge, at the path dependency of pubspec.yaml.
const _bridgeApi =
    '../../packages/mooze_core_bridge/lib/src/rust/api/core.dart';

const _liquidService = 'lib/infra/core/core_liquid_wallet_service.dart';

/// The members of `MoozeCore` that sign and broadcast: those that answer a
/// [BroadcastResultDto].
Set<String> _bridgeBroadcasts() => {
  for (final m in RegExp(
    r'Future<BroadcastResultDto>\s+(\w+)\s*\(',
  ).allMatches(File(_bridgeApi).readAsStringSync()))
    m[1]!,
};

/// The names of the members [source] calls.
Set<String> _calls(String source) => {
  for (final m in RegExp(r'\.(\w+)\s*\(').allMatches(source)) m[1]!,
};

/// The methods of the interface [name], and of every interface it
/// implements, that answer a `BroadcastResult`.
Set<String> _broadcastMethods(String name) {
  final declaration = RegExp(
    '^(?:abstract )?(?:interface )?class $name\\b([^{]*)\\{',
    multiLine: true,
  );
  final source = [
    for (final file in Directory('lib/domain').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart')) file.readAsStringSync(),
  ].singleWhere(declaration.hasMatch);
  final header = declaration.firstMatch(source)![1]!;
  final parents = header.contains('implements')
      ? header.split('implements').last.split(',').map((p) => p.trim())
      : const <String>[];
  return {
    for (final m in RegExp(
      r'BroadcastResult>+\s+(\w+)\s*\(',
    ).allMatches(source))
      m[1]!,
    for (final parent in parents) ..._broadcastMethods(parent),
  };
}
