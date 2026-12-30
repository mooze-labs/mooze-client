import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/swap/presentation/providers/sideshift_swap_quote_controller.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../../support/fake_clock.dart';
import '../../cross_chain/support/fake_cross_chain.dart';

/// [FakeSideshiftSwapRepository] whose quotes wait for [hold] when set.
class _HeldRepository extends FakeSideshiftSwapRepository {
  Completer<void>? hold;

  @override
  TaskEither<CrossChainFailure, SideshiftSwapQuote> quote(
    SideshiftSwapPair pair,
    int depositUnits,
  ) {
    final answer = super.quote(pair, depositUnits);
    final wait = hold;
    if (wait == null) return answer;
    return TaskEither(() async {
      await wait.future;
      return answer.run();
    });
  }
}

void main() {
  final btcToUsdt = SideshiftSwapPair.of(Asset.btc, Asset.usdt)!;
  final usdtToBtc = SideshiftSwapPair.of(Asset.usdt, Asset.btc)!;
  late _HeldRepository repository;
  late FakeClock clock;

  setUp(() {
    repository = _HeldRepository();
    // The fake quotes of the repository start at the real time.
    clock = FakeClock(DateTime.now());
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        sideshiftSwapRepositoryProvider.overrideWithValue(repository),
        clockProvider.overrideWithValue(clock),
      ],
    );
    addTearDown(c.dispose);
    c.listen(sideshiftSwapQuoteControllerProvider, (_, _) {});
    return c;
  }

  SideshiftSwapQuoteController controllerOf(ProviderContainer c) =>
      c.read(sideshiftSwapQuoteControllerProvider.notifier);

  /// A call as the fake records it.
  String call(String operation, SideshiftSwapPair pair, [int? units]) => [
    operation,
    '${pair.from.name}->${pair.to.name}',
    ?units?.toString(),
  ].join(' ');

  SideshiftSwapQuoteRequest btc(int sats) =>
      SideshiftSwapQuoteRequest(pair: btcToUsdt, depositUnits: sats);

  /// A quote of [request] that expires [life] after the clock.
  SideshiftSwapQuote quoteOf(
    SideshiftSwapQuoteRequest request, {
    Duration life = const Duration(minutes: 15),
  }) => sideshiftSwapQuote(
    request.pair,
    request.depositUnits,
    now: clock.now().subtract(const Duration(minutes: 15)).add(life),
  );

  test('a valid amount gets its quote, the limits and the balance '
      'checked first', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));

    await controllerOf(c).request(btc(100000), spendableUnits: 1000000);

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.isReadyFor(btc(100000)), isTrue);
    expect(state.quoteFor(btc(100000))!.settleUnits, 100000 * 95120);
    expect(state.limits!.minUnits, 6206);
    expect(repository.calls, [
      'canSwap',
      call('limits', btcToUsdt),
      call('quote', btcToUsdt, 100000),
    ]);
  });

  test('an amount below the minimum asks SideShift no quote', () async {
    final c = container();

    await controllerOf(c).request(btc(6205), spendableUnits: 1000000);

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.issueFor(btc(6205)), SideshiftSwapAmountIssue.belowMinimum);
    expect(state.isReadyFor(btc(6205)), isFalse);
    expect(repository.calls.where((c) => c.startsWith('quote')), isEmpty);
  });

  test('an amount above the maximum asks SideShift no quote', () async {
    final c = container();
    repository.limitsResult = const Right(
      SideshiftSwapLimits(minUnits: 6206, maxUnits: 500000, rate: '95120'),
    );

    await controllerOf(c).request(btc(500001), spendableUnits: 1000000);

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.issueFor(btc(500001)), SideshiftSwapAmountIssue.aboveMaximum);
    expect(state.limits!.maxUnits, 500000);
    expect(repository.calls.where((c) => c.startsWith('quote')), isEmpty);
  });

  test('an amount above the balance asks SideShift nothing', () async {
    final c = container();

    await controllerOf(c).request(btc(200000), spendableUnits: 199999);
    await controllerOf(c).request(btc(100000), spendableUnits: 0);

    expect(
      c.read(sideshiftSwapQuoteControllerProvider).issueFor(btc(100000)),
      SideshiftSwapAmountIssue.aboveBalance,
    );
    expect(repository.calls, isEmpty);
  });

  test('an unknown balance is left to the core', () async {
    final c = container();

    await controllerOf(c).request(btc(200000));

    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(200000)),
      isTrue,
    );
  });

  test('the permission and the limits of a pair are asked once', () async {
    final c = container();

    await controllerOf(c).request(btc(100000));
    await controllerOf(c).request(btc(200000));

    expect(repository.calls, [
      'canSwap',
      call('limits', btcToUsdt),
      call('quote', btcToUsdt, 100000),
      call('quote', btcToUsdt, 200000),
    ]);
  });

  test('a fresh quote of the same amount is kept: SideShift counts '
      'quotes', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));

    await controllerOf(c).request(btc(100000));
    await controllerOf(c).request(btc(100000));

    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(1));
  });

  test('a quote with less than a minute left is asked again', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));
    await controllerOf(c).request(btc(100000));

    clock.advance(const Duration(minutes: 14, seconds: 1));
    repository.quoteResult = Right(
      quoteOf(btc(100000), life: const Duration(minutes: 29)),
    );
    await controllerOf(c).request(btc(100000));

    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(2));
  });

  test('SideShift refusing the user asks nothing more', () async {
    final c = container();
    repository.canSwapResult = const Right(false);

    await controllerOf(c).request(btc(100000));
    await controllerOf(c).request(btc(200000));

    expect(
      c
          .read(sideshiftSwapQuoteControllerProvider)
          .failureFor(btc(200000))!
          .code,
      CrossChainErrorCode.regionBlocked,
    );
    // The limits went out with the permission; no quote follows.
    expect(repository.calls, ['canSwap', call('limits', btcToUsdt)]);
  });

  test('prepare asks the permission and the limits at once, and a quote '
      'asked meanwhile waits for the same answers', () async {
    final c = container();

    controllerOf(c).prepare(btcToUsdt);
    await controllerOf(c).request(btc(100000));

    expect(repository.calls, [
      'canSwap',
      call('limits', btcToUsdt),
      call('quote', btcToUsdt, 100000),
    ]);
    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(100000)),
      isTrue,
    );
  });

  test('limits that failed in prepare are asked again by the quote', () async {
    final c = container();
    repository.limitsResult = const Left(
      CrossChainFailure(CrossChainErrorCode.network),
    );
    controllerOf(c).prepare(btcToUsdt);
    await Future<void>.delayed(Duration.zero);

    repository.limitsResult = null;
    await controllerOf(c).request(btc(100000));

    expect(repository.calls.where((c) => c.startsWith('limits')), hasLength(2));
    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(100000)),
      isTrue,
    );
  });

  test('a failed permission check is asked again by the next amount', () async {
    final c = container();
    repository.canSwapResult = const Left(
      CrossChainFailure(CrossChainErrorCode.network),
    );
    await controllerOf(c).request(btc(100000));
    expect(
      c
          .read(sideshiftSwapQuoteControllerProvider)
          .failureFor(btc(100000))!
          .code,
      CrossChainErrorCode.network,
    );

    repository.canSwapResult = const Right(true);
    await controllerOf(c).request(btc(200000));

    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(200000)),
      isTrue,
    );
    expect(repository.calls.where((c) => c == 'canSwap'), hasLength(2));
  });

  test('a refused quote shows why', () async {
    final c = container();
    repository.quoteResult = const Left(
      CrossChainFailure(CrossChainErrorCode.insufficientFunds),
    );

    await controllerOf(c).request(btc(100000));

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(
      state.failureFor(btc(100000))!.code,
      CrossChainErrorCode.insufficientFunds,
    );
    expect(state.quoteFor(btc(100000)), isNull);
  });

  test('a limit in a refusal replaces the known one', () async {
    final c = container();
    repository.quoteResult = const Left(
      CrossChainFailure(CrossChainErrorCode.belowMinimum, limit: '0.002'),
    );
    await controllerOf(c).request(btc(100000));

    var state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.issueFor(btc(100000)), SideshiftSwapAmountIssue.belowMinimum);
    expect(state.limits!.minUnits, 200000);
    expect(state.limits!.maxUnits, 124000000);

    // The next amount below it asks SideShift nothing.
    await controllerOf(c).request(btc(150000));
    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(1));

    repository.quoteResult = const Left(
      CrossChainFailure(CrossChainErrorCode.aboveMaximum, limit: '0.0025'),
    );
    await controllerOf(c).request(btc(300000));
    state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.issueFor(btc(300000)), SideshiftSwapAmountIssue.aboveMaximum);
    expect(state.limits!.maxUnits, 250000);
  });

  test('a pair that is off is asked once, for the whole session', () async {
    final c = container();
    repository.quoteResult = const Left(
      CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
    );
    await controllerOf(c).request(btc(100000));
    expect(c.read(sideshiftRefusedPairsProvider), {btcToUsdt});
    final asked = repository.calls.length;

    // Another amount, the choice of the pair and a new screen.
    await controllerOf(c).request(btc(200000));
    controllerOf(c).prepare(btcToUsdt);
    c.invalidate(sideshiftSwapQuoteControllerProvider);
    await controllerOf(c).request(btc(300000));

    expect(
      c
          .read(sideshiftSwapQuoteControllerProvider)
          .failureFor(btc(300000))!
          .code,
      CrossChainErrorCode.pairNotAllowed,
    );
    expect(repository.calls, hasLength(asked));

    // The other direction has a switch of its own.
    repository.quoteResult = null;
    final back = SideshiftSwapQuoteRequest(
      pair: usdtToBtc,
      depositUnits: 1000000000,
    );
    await controllerOf(c).request(back);
    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(back),
      isTrue,
    );
  });

  test('a quote of another amount is never offered', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(99999)));

    await controllerOf(c).request(btc(100000));

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.failureFor(btc(100000))!.code, CrossChainErrorCode.unexpected);
    expect(state.isReadyFor(btc(100000)), isFalse);
  });

  test('a quote within 30 s of its expiry is refused', () async {
    final c = container();
    repository.quoteResult = Right(
      quoteOf(btc(100000), life: const Duration(seconds: 30)),
    );

    await controllerOf(c).request(btc(100000));

    expect(
      c
          .read(sideshiftSwapQuoteControllerProvider)
          .failureFor(btc(100000))!
          .code,
      CrossChainErrorCode.quoteExpired,
    );
  });

  test('a quote can be confirmed until 30 s before it expires', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));
    await controllerOf(c).request(btc(100000));
    final state = c.read(sideshiftSwapQuoteControllerProvider);

    expect(state.canConfirm(btc(100000), clock.now()), isTrue);
    expect(
      state.canConfirm(
        btc(100000),
        clock.now().add(const Duration(minutes: 14, seconds: 29)),
      ),
      isTrue,
    );
    expect(
      state.canConfirm(
        btc(100000),
        clock.now().add(const Duration(minutes: 14, seconds: 30)),
      ),
      isFalse,
    );
    expect(state.canConfirm(btc(100001), clock.now()), isFalse);
  });

  test('a late answer of an older amount never shows', () async {
    final c = container();
    final hold = Completer<void>();
    repository.hold = hold;
    final first = controllerOf(c).request(btc(100000));
    await Future<void>.delayed(Duration.zero);

    repository.hold = null;
    await controllerOf(c).request(btc(200000));
    hold.complete();
    await first;

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.isReadyFor(btc(200000)), isTrue);
    expect(state.quoteFor(btc(100000)), isNull);
  });

  test('a quote asked again keeps the old one while it loads', () async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));
    await controllerOf(c).request(btc(100000));
    final hold = Completer<void>();
    repository.hold = hold;

    final refresh = controllerOf(c).refresh();
    await Future<void>.delayed(Duration.zero);

    final state = c.read(sideshiftSwapQuoteControllerProvider);
    expect(state.isLoadingFor(btc(100000)), isTrue);
    expect(state.isReadyFor(btc(100000)), isFalse);
    expect(state.quoteFor(btc(100000)), isNotNull);
    hold.complete();
    await refresh;
    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(100000)),
      isTrue,
    );
  });

  test('clear forgets the quote and drops an answer on the way', () async {
    final c = container();
    final hold = Completer<void>();
    repository.hold = hold;
    final pending = controllerOf(c).request(btc(100000));
    await Future<void>.delayed(Duration.zero);

    controllerOf(c).clear();
    hold.complete();
    await pending;

    expect(
      c.read(sideshiftSwapQuoteControllerProvider).status,
      SideshiftSwapQuoteStatus.idle,
    );
  });

  test('Max is the core largest deposit of the pair', () async {
    final c = container();
    repository.maxResult = const Right(987654);

    final max = await controllerOf(c).maxDeposit(usdtToBtc);

    expect(max, const Right<CrossChainFailure, int>(987654));
    expect(repository.calls, [call('max', usdtToBtc)]);
  });

  testWidgets('a quote is asked again a minute before it expires', (
    tester,
  ) async {
    final c = container();
    repository.quoteResult = Right(quoteOf(btc(100000)));
    await controllerOf(c).request(btc(100000));
    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(1));

    await tester.pump(const Duration(minutes: 13, seconds: 59));
    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(1));

    clock.advance(const Duration(minutes: 14));
    repository.quoteResult = Right(
      quoteOf(btc(100000), life: const Duration(minutes: 29)),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(repository.calls.where((c) => c.startsWith('quote')), hasLength(2));
    expect(
      c.read(sideshiftSwapQuoteControllerProvider).isReadyFor(btc(100000)),
      isTrue,
    );
    c.dispose();
  });
}
