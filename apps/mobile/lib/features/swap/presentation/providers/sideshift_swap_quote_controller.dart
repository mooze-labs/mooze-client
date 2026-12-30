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

/// Why an amount gets no quote, found from the limits before SideShift is
/// asked for one, or from the limit in its refusal. [aboveBalance] is found
/// before SideShift is asked anything.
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
/// An amount above the balance asks SideShift nothing. Otherwise it asks
/// once whether SideShift serves the user, keeps the limits of each pair,
/// and checks the amount against them before SideShift is asked for a
/// quote: a quote creates nothing, but SideShift counts them.
/// The permission and the limits are asked at once, and [prepare] asks
/// them as soon as the screen shows the pair, so a quote then waits for
/// SideShift once. A newer request supersedes an older one, so a late
/// answer never shows.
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

  /// The permission check on the way, shared by every call that needs it.
  Future<CrossChainFailure?>? _allowedCheck;

  final _limits = <SideshiftSwapPair, SideshiftSwapLimits>{};

  /// The limits on the way, shared by every call that needs them.
  final _limitsLoading =
      <
        SideshiftSwapPair,
        Future<Either<CrossChainFailure, SideshiftSwapLimits>>
      >{};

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

  /// Asks what every quote of [pair] needs, before any amount: whether
  /// SideShift serves the user and the limits of the pair. Each is asked
  /// once; a failure is asked again by the next quote.
  void prepare(SideshiftSwapPair pair) {
    if (_isRefused(pair)) return;
    unawaited(_checkAllowed());
    unawaited(_limitsOf(pair));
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
    // What the wallet does not have is not worth asking SideShift about.
    final spendable = _spendable;
    if (spendable != null && request.depositUnits > spendable) {
      return _fail(request, issue: SideshiftSwapAmountIssue.aboveBalance);
    }
    // Nor is a pair the backend has switched off.
    if (_isRefused(request.pair)) {
      return _fail(
        request,
        failure: const CrossChainFailure(CrossChainErrorCode.pairNotAllowed),
      );
    }
    final kept = state.quoteFor(request);
    state = SideshiftSwapQuoteState._(
      SideshiftSwapQuoteStatus.loading,
      request: request,
      quote: kept,
      quotedAt: kept == null ? null : state.quotedAt,
      limits: _limits[request.pair],
    );

    // Both at once; the refusal of the user is read first.
    final allowed = _checkAllowed();
    final asked = _limitsOf(request.pair);
    final refused = await allowed;
    if (number != _latest) return;
    if (refused != null) return _fail(request, failure: refused);

    final limits = await asked;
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
      (failure) => _refuse(request, failure, known),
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

  /// SideShift or the backend gave no quote. What the refusal says about
  /// the pair is kept: that it is off, or its limit of this moment.
  void _refuse(
    SideshiftSwapQuoteRequest request,
    CrossChainFailure failure,
    SideshiftSwapLimits limits,
  ) {
    if (failure.code == CrossChainErrorCode.pairNotAllowed) {
      ref
          .read(sideshiftRefusedPairsProvider.notifier)
          .update((pairs) => {...pairs, request.pair});
    }
    final units = failure.limitUnits;
    final newer = switch (failure.code) {
      CrossChainErrorCode.belowMinimum when units != null =>
        SideshiftSwapLimits(
          minUnits: units,
          maxUnits: limits.maxUnits,
          rate: limits.rate,
        ),
      CrossChainErrorCode.aboveMaximum when units != null =>
        SideshiftSwapLimits(
          minUnits: limits.minUnits,
          maxUnits: units,
          rate: limits.rate,
        ),
      _ => limits,
    };
    _limits[request.pair] = newer;
    _fail(
      request,
      failure: failure,
      issue: _issueOf(request, newer),
      limits: newer,
    );
  }

  bool _isRefused(SideshiftSwapPair pair) =>
      ref.read(sideshiftRefusedPairsProvider).contains(pair);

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
  Future<CrossChainFailure?> _checkAllowed() {
    final known = _allowed;
    if (known != null) return Future.value(_refusalOf(known));
    return _allowedCheck ??= () async {
      final result = await _repository.canSwap().run();
      _allowedCheck = null;
      switch (result) {
        case Left(:final value):
          return value;
        case Right(:final value):
          _allowed = value;
          return _refusalOf(value);
      }
    }();
  }

  static CrossChainFailure? _refusalOf(bool allowed) => allowed
      ? null
      : const CrossChainFailure(CrossChainErrorCode.regionBlocked);

  Future<Either<CrossChainFailure, SideshiftSwapLimits>> _limitsOf(
    SideshiftSwapPair pair,
  ) {
    final known = _limits[pair];
    if (known != null) return Future.value(Right(known));
    return _limitsLoading[pair] ??= () async {
      final result = await _repository.limits(pair).run();
      _limitsLoading.remove(pair);
      result.match((_) {}, (limits) => _limits[pair] = limits);
      return result;
    }();
  }

  SideshiftSwapAmountIssue? _issueOf(
    SideshiftSwapQuoteRequest request,
    SideshiftSwapLimits limits,
  ) {
    final units = request.depositUnits;
    if (units < limits.minUnits) return SideshiftSwapAmountIssue.belowMinimum;
    if (units > limits.maxUnits) return SideshiftSwapAmountIssue.aboveMaximum;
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
