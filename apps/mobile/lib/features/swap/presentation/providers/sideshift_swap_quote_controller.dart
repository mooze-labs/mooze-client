import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;
import 'package:mooze_mobile/app/network/app_network.dart';
import 'package:mooze_mobile/features/cross_chain/di/cross_chain_providers.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/cross_chain_failure.dart';
import 'package:mooze_mobile/features/cross_chain/domain/entities/sideshift_swap.dart';
import 'package:mooze_mobile/features/cross_chain/domain/repositories/cross_chain_repository.dart';

import 'sideshift_swap_execution_provider.dart';

/// Whether the swaps through SideShift run on the network of the app:
/// mainnet only, since SideShift has no test network. The swap screen says
/// so and asks nothing, as it does for pegs.
final sideshiftSwapsAvailableProvider = Provider<bool>(
  (ref) => !ref.watch(appNetworkProvider).isTest,
);

/// Time kept before a quote expires. A deposit sent later may reach
/// SideShift after the quote, which then refunds it; the core itself
/// refuses a quote with less than 60 s left.
const sideshiftSwapExpirySafety = Duration(seconds: 30);

/// A quote with less time than this left is asked again, so the one on
/// screen can always be confirmed.
const sideshiftSwapRefreshLead = Duration(seconds: 60);

/// The amount the user wants to give in a pair, as the swap screen holds
/// it.
class SideshiftSwapQuoteRequest {
  const SideshiftSwapQuoteRequest({
    required this.pair,
    required this.depositUnits,
  });

  final SideshiftSwapPair pair;

  /// Base units of the asset given, 8 decimals.
  final int depositUnits;

  @override
  bool operator ==(Object other) =>
      other is SideshiftSwapQuoteRequest &&
      other.pair == pair &&
      other.depositUnits == depositUnits;

  @override
  int get hashCode => Object.hash(pair, depositUnits);
}

/// Why an amount gets no quote, found before SideShift is asked.
enum SideshiftSwapAmountIssue { belowMinimum, aboveMaximum, aboveBalance }

enum SideshiftSwapQuoteStatus { idle, loading, ready, failed }

/// The quote of a SideShift swap, and the request it answers.
class SideshiftSwapQuoteState {
  const SideshiftSwapQuoteState._(
    this.status, {
    this.request,
    this.quote,
    this.quotedAt,
    this.limits,
    this.issue,
    this.failure,
  });

  const SideshiftSwapQuoteState.idle() : this._(SideshiftSwapQuoteStatus.idle);

  final SideshiftSwapQuoteStatus status;
  final SideshiftSwapQuoteRequest? request;

  /// The quote of [request]. While a new one loads for the same request,
  /// the old one stays, so the amounts on screen do not blink.
  final SideshiftSwapQuote? quote;

  /// When [quote] arrived, for the countdown of the confirm sheet.
  final DateTime? quotedAt;

  /// The limits of the pair of [request], once known.
  final SideshiftSwapLimits? limits;
  final SideshiftSwapAmountIssue? issue;
  final CrossChainFailure? failure;

  /// True when the quote of [current] is ready. A quote of another amount
  /// or pair does not count.
  bool isReadyFor(SideshiftSwapQuoteRequest current) =>
      status == SideshiftSwapQuoteStatus.ready && request == current;

  bool isLoadingFor(SideshiftSwapQuoteRequest current) =>
      status == SideshiftSwapQuoteStatus.loading && request == current;

  /// The quote of [current], ready or being asked again.
  SideshiftSwapQuote? quoteFor(SideshiftSwapQuoteRequest current) =>
      request == current ? quote : null;

  /// Why [current] got no quote, from the limits or the balance.
  SideshiftSwapAmountIssue? issueFor(SideshiftSwapQuoteRequest current) =>
      status == SideshiftSwapQuoteStatus.failed && request == current
      ? issue
      : null;

  /// Why the core or SideShift refused [current].
  CrossChainFailure? failureFor(SideshiftSwapQuoteRequest current) =>
      status == SideshiftSwapQuoteStatus.failed && request == current
      ? failure
      : null;

  /// The last moment the quote may be confirmed.
  DateTime? get cutoff => quote?.expiresAt.subtract(sideshiftSwapExpirySafety);

  /// True while the quote of [current] is ready and may still be confirmed
  /// at [now].
  bool canConfirm(SideshiftSwapQuoteRequest current, DateTime now) {
    final last = cutoff;
    return isReadyFor(current) && last != null && now.isBefore(last);
  }
}

/// Quote of a swap through SideShift on the swap screen, like the peg
/// quote of BTC against L-BTC.
///
/// It asks once whether SideShift serves the user, keeps the limits of
/// each pair, and checks the amount against them and the balance before
/// SideShift is asked: a quote creates nothing, but SideShift counts them.
/// A newer request supersedes an older one, so a late answer never shows.
///
/// A quote is fixed for 15 minutes: the user receives exactly what it says.
/// A fresh quote of the same amount is kept; one with less than
/// [sideshiftSwapRefreshLead] left is asked again.
class SideshiftSwapQuoteController
    extends AutoDisposeNotifier<SideshiftSwapQuoteState> {
  /// Counts the requests. An answer whose number is no longer the last one
  /// belongs to an older amount.
  int _latest = 0;

  /// Asks the quote again before it runs out.
  Timer? _refresh;

  /// SideShift's answer to whether it serves the user, once known.
  bool? _allowed;

  final _limits = <SideshiftSwapPair, SideshiftSwapLimits>{};

  /// The balance of the asset given, as the screen last passed it.
  int? _spendable;

  SideshiftSwapRepository get _repository =>
      ref.read(sideshiftSwapRepositoryProvider);

  @override
  SideshiftSwapQuoteState build() {
    // An answer that lands after the screen closed is dropped.
    ref.onDispose(() {
      _latest++;
      _refresh?.cancel();
    });
    return const SideshiftSwapQuoteState.idle();
  }

  /// Asks the quote of [request]. [spendableUnits] is the balance of the
  /// asset given; null when unknown, and the core checks it then.
  Future<void> request(
    SideshiftSwapQuoteRequest request, {
    int? spendableUnits,
  }) {
    _spendable = spendableUnits;
    final quote = state.quoteFor(request);
    if (state.isReadyFor(request) &&
        quote != null &&
        _timeLeft(quote) > sideshiftSwapRefreshLead) {
      return Future.value();
    }
    return _run(request);
  }

  /// Asks the quote on screen again, for example once it expired.
  Future<void> refresh() {
    final current = state.request;
    return current == null ? Future.value() : _run(current);
  }

  /// The largest amount the wallet can give in [pair], the deposit's fees
  /// already taken.
  Future<Either<CrossChainFailure, int>> maxDeposit(SideshiftSwapPair pair) =>
      _repository.maxDeposit(pair).run();

  /// Forgets the quote, for example when the amount is empty.
  void clear() {
    _latest++;
    _refresh?.cancel();
    _refresh = null;
    state = const SideshiftSwapQuoteState.idle();
  }

  Future<void> _run(SideshiftSwapQuoteRequest request) async {
    final number = ++_latest;
    _refresh?.cancel();
    _refresh = null;
    final kept = state.quoteFor(request);
    state = SideshiftSwapQuoteState._(
      SideshiftSwapQuoteStatus.loading,
      request: request,
      quote: kept,
      quotedAt: kept == null ? null : state.quotedAt,
      limits: _limits[request.pair],
    );

    final refused = await _checkAllowed();
    if (number != _latest) return;
    if (refused != null) return _fail(request, failure: refused);

    final limits = await _limitsOf(request.pair);
    if (number != _latest) return;
    final SideshiftSwapLimits known;
    switch (limits) {
      case Left(:final value):
        return _fail(request, failure: value);
      case Right(:final value):
        known = value;
    }
    final issue = _issueOf(request, known);
    if (issue != null) return _fail(request, issue: issue, limits: known);

    final result = await _repository
        .quote(request.pair, request.depositUnits)
        .run();
    if (number != _latest) return;
    result.match(
      (failure) => _fail(request, failure: failure, limits: known),
      (quote) => _accept(request, quote, known),
    );
  }

  void _accept(
    SideshiftSwapQuoteRequest request,
    SideshiftSwapQuote quote,
    SideshiftSwapLimits limits,
  ) {
    // The review shows what the confirm pays. A quote of anything else is
    // never offered.
    if (quote.pair != request.pair ||
        quote.depositUnits != request.depositUnits) {
      return _fail(
        request,
        failure: const CrossChainFailure(
          CrossChainErrorCode.unexpected,
          rawMessage: 'the quote does not match the amount',
        ),
        limits: limits,
      );
    }
    final left = _timeLeft(quote);
    if (left <= sideshiftSwapExpirySafety) {
      return _fail(
        request,
        failure: const CrossChainFailure(CrossChainErrorCode.quoteExpired),
        limits: limits,
      );
    }
    state = SideshiftSwapQuoteState._(
      SideshiftSwapQuoteStatus.ready,
      request: request,
      quote: quote,
      quotedAt: ref.read(clockProvider).now(),
      limits: limits,
    );
    final wait = left - sideshiftSwapRefreshLead;
    if (wait > Duration.zero) {
      _refresh = Timer(wait, () {
        // A deposit being paid keeps its quote on screen.
        if (state.request != request) return;
        if (ref.read(sideshiftSwapExecutionProvider)) return;
        unawaited(_run(request));
      });
    }
  }

  void _fail(
    SideshiftSwapQuoteRequest request, {
    CrossChainFailure? failure,
    SideshiftSwapAmountIssue? issue,
    SideshiftSwapLimits? limits,
  }) {
    state = SideshiftSwapQuoteState._(
      SideshiftSwapQuoteStatus.failed,
      request: request,
      limits: limits ?? _limits[request.pair],
      issue: issue,
      failure: failure,
    );
  }

  /// Null when SideShift serves the user. A failure is asked again by the
  /// next request; an answer is kept for the screen.
  Future<CrossChainFailure?> _checkAllowed() async {
    final known = _allowed;
    if (known == null) {
      final result = await _repository.canSwap().run();
      switch (result) {
        case Left(:final value):
          return value;
        case Right(:final value):
          _allowed = value;
      }
    }
    return _allowed!
        ? null
        : const CrossChainFailure(CrossChainErrorCode.regionBlocked);
  }

  Future<Either<CrossChainFailure, SideshiftSwapLimits>> _limitsOf(
    SideshiftSwapPair pair,
  ) async {
    final known = _limits[pair];
    if (known != null) return Right(known);
    final result = await _repository.limits(pair).run();
    result.match((_) {}, (limits) => _limits[pair] = limits);
    return result;
  }

  SideshiftSwapAmountIssue? _issueOf(
    SideshiftSwapQuoteRequest request,
    SideshiftSwapLimits limits,
  ) {
    final units = request.depositUnits;
    if (units < limits.minUnits) return SideshiftSwapAmountIssue.belowMinimum;
    if (units > limits.maxUnits) return SideshiftSwapAmountIssue.aboveMaximum;
    final spendable = _spendable;
    if (spendable != null && units > spendable) {
      return SideshiftSwapAmountIssue.aboveBalance;
    }
    return null;
  }

  Duration _timeLeft(SideshiftSwapQuote quote) =>
      quote.expiresAt.difference(ref.read(clockProvider).now());
}

final sideshiftSwapQuoteControllerProvider =
    NotifierProvider.autoDispose<
      SideshiftSwapQuoteController,
      SideshiftSwapQuoteState
    >(SideshiftSwapQuoteController.new);
