import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart' show Either;
import 'package:mooze_mobile/shared/analytics/events.dart';

import '../../../domain/entities/cross_chain_address_issue.dart';
import '../../../domain/entities/cross_chain_failure.dart';
import '../../../domain/entities/cross_chain_network.dart';
import '../../../domain/entities/cross_chain_quote.dart';
import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/repositories/cross_chain_repository.dart';

/// Steps of the send flow.
enum CrossChainSendPhase {
  /// The user picks the coin and the network and types the address and the
  /// amount.
  editing,

  /// The app asks for a quote. Nothing is created.
  quoting,

  /// A quote waits for the confirm slide.
  review,

  /// The core creates the transfer and pays its deposit.
  executing,

  /// The deposit left the wallet. SideShift has not delivered it yet: the
  /// screens never call this "completed".
  sent,

  /// The app cannot tell whether a transfer was created or paid. The flow
  /// offers no retry.
  outcomeUnknown,
}

/// What the address field says about the typed address.
enum CrossChainAddressStatus {
  /// Nothing typed yet.
  none,

  /// A valid address of the chosen network.
  valid,

  /// Spaces or line breaks inside. Never trimmed: the user copies again.
  whitespace,

  /// A Liquid address: that is a normal send.
  liquid,

  /// Not an address of the chosen network, nor of any other.
  malformed,

  /// An address of another offered network: the screen offers the switch.
  otherNetwork,

  /// An address of a network the app offers only for another coin, for
  /// example a TRON address while USDC is chosen. The user changes the
  /// coin; the app never does it for them.
  otherCoin,

  /// An address of a network the app does not offer.
  unsupportedNetwork,

  /// No network chosen yet, and the address fits none.
  noMatch,

  /// No network chosen yet, and the address fits offered networks: the
  /// screen offers them.
  chooseNetwork,

  /// No coin chosen yet, and the address fits networks of more than one
  /// coin (an EVM or a Solana address): the user picks the coin first.
  chooseCoin,
}

/// Why the typed amount cannot be quoted.
enum CrossChainAmountIssue { invalid, belowMinimum, aboveMaximum, aboveBalance }

/// State of the send flow, shared by its screens.
class CrossChainSendState {
  const CrossChainSendState({
    this.networks = const [],
    this.coin,
    this.network,
    this.address = '',
    this.addressStatus = CrossChainAddressStatus.none,
    this.suggestedNetworks = const [],
    this.amountText = '',
    this.amountUnits,
    this.amountMalformed = false,
    this.balanceUnits,
    this.limits,
    this.minUnits,
    this.maxUnits,
    this.limitsLoading = false,
    this.limitsFailure,
    this.quote,
    this.quoteCutoff,
    this.quoteUsed = false,
    this.phase = CrossChainSendPhase.editing,
    this.failure,
    this.result,
  });

  /// The routes the app offers, one per coin and network, in display
  /// order.
  final List<CrossChainNetworkInfo> networks;

  /// The coin that arrives, USDT or USDC. The wallet always pays USDT on
  /// Liquid. None at first when several coins have routes: the user picks
  /// the coin that the card or wallet accepts.
  final CrossChainCoin? coin;

  /// The destination route the user chose, of [coin]. None at first: the
  /// user picks the network of the card or wallet that receives.
  final CrossChainNetworkInfo? network;

  /// The destination exactly as typed, pasted or scanned.
  final String address;
  final CrossChainAddressStatus addressStatus;

  /// Offered routes, other than the chosen one, on which [address] is
  /// valid. An EVM address fits several: the user picks one. All of one
  /// coin: of [coin] when it is chosen.
  final List<CrossChainNetworkInfo> suggestedNetworks;

  /// The typed amount as a plain decimal text (`10.5`).
  final String amountText;

  /// USDT-Liquid base units of [amountText], or null when empty or invalid.
  final int? amountUnits;

  /// The amount text is not a number the wallet can send.
  final bool amountMalformed;

  /// USDT the wallet holds, in base units, or null while unknown.
  final int? balanceUnits;

  /// Limits of the pair USDT-Liquid → [network], as SideShift writes them,
  /// in USDT.
  final CrossChainPairLimits? limits;
  final int? minUnits;
  final int? maxUnits;
  final bool limitsLoading;
  final CrossChainFailure? limitsFailure;

  /// The quote under review. It stays, expired or used, until a new one
  /// replaces it, so the review keeps its content.
  final CrossChainQuote? quote;

  /// Last moment, on the device clock, at which the app still sends:
  /// [CrossChainSendController.expirySafety] before the quote expires.
  final DateTime? quoteCutoff;

  /// A send of [quote] was tried and failed. The same quote is never sent
  /// again: the next try needs a new one.
  final bool quoteUsed;

  final CrossChainSendPhase phase;

  /// The last failure of a quote or a send. For
  /// [CrossChainSendPhase.outcomeUnknown] without a [result], the failure
  /// that left the outcome unknown.
  final CrossChainFailure? failure;

  /// The result of the send, from [CrossChainSendPhase.sent] or an unknown
  /// broadcast on.
  final CrossChainSendResult? result;

  /// The coins that have routes, in display order.
  List<CrossChainCoin> get coins => coinsOf(networks);

  /// The routes of the chosen [coin], or none before a coin is chosen.
  List<CrossChainNetworkInfo> get coinNetworks {
    final chosen = coin;
    if (chosen == null) return const [];
    return [
      for (final info in networks)
        if (info.coin == chosen) info,
    ];
  }

  /// The coins of [routes], each once, in the order of their first route.
  static List<CrossChainCoin> coinsOf(List<CrossChainNetworkInfo> routes) => [
    ...{for (final info in routes) info.coin},
  ];

  /// True while the controller waits for the core.
  bool get isBusy =>
      phase == CrossChainSendPhase.quoting ||
      phase == CrossChainSendPhase.executing;

  /// The flow ended: the screens leave for home, never back to the form.
  bool get isFinished =>
      phase == CrossChainSendPhase.sent ||
      phase == CrossChainSendPhase.outcomeUnknown;

  /// Why the amount cannot be quoted, or null.
  CrossChainAmountIssue? get amountIssue {
    if (amountMalformed) return CrossChainAmountIssue.invalid;
    final units = amountUnits;
    if (units == null) return null;
    if (units <= 0) return CrossChainAmountIssue.invalid;
    final min = minUnits;
    if (min != null && units < min) return CrossChainAmountIssue.belowMinimum;
    final max = maxUnits;
    if (max != null && units > max) return CrossChainAmountIssue.aboveMaximum;
    final balance = balanceUnits;
    if (balance != null && units > balance) {
      return CrossChainAmountIssue.aboveBalance;
    }
    return null;
  }

  /// The largest amount the user can send: the balance, capped at the
  /// maximum of the pair. Null while either is unknown.
  int? get largestAmount {
    final balance = balanceUnits;
    final max = maxUnits;
    if (balance == null || max == null) return null;
    return math.min(balance, max);
  }

  /// True when the form holds everything a quote needs, within the limits.
  bool get canQuote =>
      network != null &&
      addressStatus == CrossChainAddressStatus.valid &&
      amountUnits != null &&
      amountIssue == null &&
      minUnits != null &&
      maxUnits != null &&
      !isBusy &&
      !isFinished;

  CrossChainSendState copyWith({
    List<CrossChainNetworkInfo>? networks,
    CrossChainCoin? coin,
    CrossChainNetworkInfo? network,
    bool clearNetwork = false,
    String? address,
    CrossChainAddressStatus? addressStatus,
    List<CrossChainNetworkInfo>? suggestedNetworks,
    String? amountText,
    int? amountUnits,
    bool clearAmountUnits = false,
    bool? amountMalformed,
    int? balanceUnits,
    bool clearBalance = false,
    CrossChainPairLimits? limits,
    int? minUnits,
    int? maxUnits,
    bool clearLimits = false,
    bool? limitsLoading,
    CrossChainFailure? limitsFailure,
    bool clearLimitsFailure = false,
    CrossChainQuote? quote,
    DateTime? quoteCutoff,
    bool clearQuote = false,
    bool? quoteUsed,
    CrossChainSendPhase? phase,
    CrossChainFailure? failure,
    bool clearFailure = false,
    CrossChainSendResult? result,
  }) {
    return CrossChainSendState(
      networks: networks ?? this.networks,
      coin: coin ?? this.coin,
      network: clearNetwork ? null : (network ?? this.network),
      address: address ?? this.address,
      addressStatus: addressStatus ?? this.addressStatus,
      suggestedNetworks: suggestedNetworks ?? this.suggestedNetworks,
      amountText: amountText ?? this.amountText,
      amountUnits: clearAmountUnits ? null : (amountUnits ?? this.amountUnits),
      amountMalformed: amountMalformed ?? this.amountMalformed,
      balanceUnits: clearBalance ? null : (balanceUnits ?? this.balanceUnits),
      limits: clearLimits ? null : (limits ?? this.limits),
      minUnits: clearLimits ? null : (minUnits ?? this.minUnits),
      maxUnits: clearLimits ? null : (maxUnits ?? this.maxUnits),
      limitsLoading: limitsLoading ?? this.limitsLoading,
      limitsFailure: clearLimitsFailure
          ? null
          : (limitsFailure ?? this.limitsFailure),
      quote: clearQuote ? null : (quote ?? this.quote),
      quoteCutoff: clearQuote ? null : (quoteCutoff ?? this.quoteCutoff),
      quoteUsed: clearQuote ? false : (quoteUsed ?? this.quoteUsed),
      phase: phase ?? this.phase,
      failure: clearFailure ? null : (failure ?? this.failure),
      result: result ?? this.result,
    );
  }
}

/// Drives the send of USDT from the wallet on Liquid to another network,
/// where it arrives as USDT or, converted, as USDC.
///
/// Its own controller, not the send flow of the wallet: that flow would
/// show SideShift's deposit address as the recipient and, after a send that
/// did not leave, fill the Liquid form with an expired deposit.
///
/// The rules that protect the money:
/// - The user picks the coin and the network. An address that fits several
///   networks, or networks of several coins, never picks one.
/// - The address is checked by the core, exactly as typed. Spaces are an
///   error, never trimmed.
/// - A quote is reviewed only when it is for the coin, the network and the
///   amount on the form, and only until [expirySafety] before it expires.
/// - One send at a time: a second confirm during a send does nothing.
/// - A quote whose send failed is never sent again; the next try asks for
///   a new quote.
/// - An unknown outcome ends the flow. Nothing offers to send again.
/// - A route the backend refuses leaves the flow; nothing takes its place.
class CrossChainSendController extends StateNotifier<CrossChainSendState> {
  CrossChainSendController({
    required CrossChainRepository repository,
    required CrossChainAddressRules rules,
    List<CrossChainNetworkInfo> networks = const [],
    DateTime Function()? now,
    void Function(AnalyticsEvent event)? track,
    void Function(CrossChainTransfer transfer)? onTransfer,
    Future<void> Function()? onFunded,
    void Function(CrossChainNetworkInfo route)? onRouteRefused,
  }) : _repository = repository,
       _rules = rules,
       _now = now ?? DateTime.now,
       _track = track,
       _onTransfer = onTransfer,
       _onFunded = onFunded,
       _onRouteRefused = onRouteRefused,
       super(_initialState(networks)) {
    if (state.network != null) _loadLimits();
  }

  /// With a single coin, or a single route of it, there is nothing to
  /// choose.
  static CrossChainSendState _initialState(
    List<CrossChainNetworkInfo> networks,
  ) {
    final coins = CrossChainSendState.coinsOf(networks);
    final coin = coins.length == 1 ? coins.single : null;
    final routes = [
      for (final info in networks)
        if (info.coin == coin) info,
    ];
    return CrossChainSendState(
      networks: networks,
      coin: coin,
      network: routes.length == 1 ? routes.single : null,
    );
  }

  /// Time kept before the quote expires. A deposit sent later may reach
  /// SideShift after the quote, which then refunds it; the core itself
  /// refuses a send with less than 60 s left.
  static const Duration expirySafety = Duration(seconds: 30);

  /// Extra L-BTC fee, as a share of the estimate, that a send still
  /// accepts. The estimate pays the wallet's own address at quote time; the
  /// deposit pays SideShift's address, may use other coins, and the fee
  /// rate can move before the slide.
  static const int feeMarginPercent = 50;

  /// Smallest extra fee accepted, in sats, for a small estimate. At the
  /// usual Liquid rate a USDT send costs a few dozen sats, so the cap stays
  /// at cents.
  static const int minFeeMarginSat = 50;

  /// Highest L-BTC fee, in sats, that a send of a quote with
  /// [feeEstimateSat] may pay: the estimate plus [feeMarginPercent], and at
  /// least [minFeeMarginSat] more. The core signs nothing above it
  /// (`fee_limit_exceeded`).
  static int maxFeeFor(int feeEstimateSat) =>
      feeEstimateSat +
      math.max(feeEstimateSat * feeMarginPercent ~/ 100, minFeeMarginSat);

  final CrossChainRepository _repository;
  final CrossChainAddressRules _rules;
  final DateTime Function() _now;
  final void Function(AnalyticsEvent event)? _track;
  final void Function(CrossChainTransfer transfer)? _onTransfer;
  final Future<void> Function()? _onFunded;
  final void Function(CrossChainNetworkInfo route)? _onRouteRefused;

  /// Changes with every new route: a limits answer of an older route is
  /// dropped.
  int _limitsRequest = 0;

  /// True from the confirm to the answer of the core, set before the first
  /// await: a second confirm sees it and stops.
  bool _sending = false;

  // ─────────────────────────────────────────── form

  /// Chooses the coin that arrives.
  ///
  /// The chosen network stays when the coin has a route on it; otherwise
  /// the user picks a network again, unless the coin has a single route.
  void selectCoin(CrossChainCoin coin) {
    if (state.isBusy || state.isFinished || coin == state.coin) return;
    final routes = [
      for (final info in state.networks)
        if (info.coin == coin) info,
    ];
    if (routes.isEmpty) return;
    final current = state.network?.network;
    final kept = routes.where((r) => r.network == current).firstOrNull;
    _setRoute(coin, kept ?? (routes.length == 1 ? routes.single : null));
  }

  /// Chooses the destination network of the chosen coin and loads its
  /// limits.
  void selectNetwork(CrossChainNetwork network) {
    final info = state.coinNetworks
        .where((n) => n.network == network)
        .firstOrNull;
    if (info != null) selectRoute(info);
  }

  /// Chooses an offered route, its coin included: a network the address
  /// belongs to, picked by the user.
  void selectRoute(CrossChainNetworkInfo route) {
    if (state.isBusy || state.isFinished) return;
    if (route == state.network || !state.networks.contains(route)) return;
    _setRoute(route.coin, route);
  }

  void _setRoute(CrossChainCoin coin, CrossChainNetworkInfo? network) {
    // An answer of the limits of the old route is dropped.
    _limitsRequest++;
    state = state.copyWith(
      coin: coin,
      network: network,
      clearNetwork: network == null,
      phase: CrossChainSendPhase.editing,
      clearLimits: true,
      limitsLoading: false,
      clearLimitsFailure: true,
      clearQuote: true,
      clearFailure: true,
    );
    _checkAddress();
    if (network != null) _loadLimits();
  }

  /// Stores the destination exactly as given and checks it.
  void setAddress(String address) {
    if (state.isBusy || state.isFinished || address == state.address) return;
    state = state.copyWith(
      address: address,
      phase: CrossChainSendPhase.editing,
      clearQuote: true,
      clearFailure: true,
    );
    _checkAddress();
  }

  /// Stores the amount, as a plain decimal text (`10.5`). The core reads
  /// it into base units, without rounding.
  void setAmountText(String text) {
    if (state.isBusy || state.isFinished || text == state.amountText) return;
    final units = text.isEmpty ? null : _rules.parseUnits(text);
    state = state.copyWith(
      amountText: text,
      amountUnits: units,
      clearAmountUnits: units == null,
      amountMalformed: text.isNotEmpty && units == null,
      phase: CrossChainSendPhase.editing,
      clearQuote: true,
      clearFailure: true,
    );
  }

  /// Fills the amount with [CrossChainSendState.largestAmount] and returns
  /// its plain decimal text, or null when it is unknown.
  String? useLargestAmount() {
    final units = state.largestAmount;
    if (units == null || units <= 0) return null;
    final text = _rules.formatUnits(units);
    setAmountText(text);
    return text;
  }

  /// Stores the USDT balance of the wallet.
  void setBalance(int? units) {
    if (units == state.balanceUnits) return;
    state = state.copyWith(balanceUnits: units, clearBalance: units == null);
  }

  /// Loads the limits of the chosen network again, after a failure.
  void retryLimits() {
    if (state.network == null || state.limitsLoading) return;
    _loadLimits();
  }

  void _checkAddress() {
    final address = state.address;
    if (address.isEmpty) {
      state = state.copyWith(
        addressStatus: CrossChainAddressStatus.none,
        suggestedNetworks: const [],
      );
      return;
    }
    final all = state.networks;
    final coin = state.coin;
    final chosen = state.network;
    final candidates = _rules.candidates(address);
    final fitting = [
      for (final info in all)
        if (candidates.contains(info.network)) info,
    ];
    // Suggestions stay within the chosen coin: switching the coin is the
    // user's choice.
    final fits = [
      for (final info in fitting)
        if ((coin == null || info.coin == coin) && info != chosen) info,
    ];
    final otherCoin = coin != null && fitting.any((i) => i.coin != coin);
    final severalCoins = CrossChainSendState.coinsOf(fits).length > 1;

    CrossChainAddressStatus status;
    if (chosen == null) {
      // The core classifies spaces and Liquid addresses on any network.
      final issue = all.isEmpty
          ? null
          : _rules.check(all.first.network, address);
      status = switch (issue) {
        CrossChainAddressIssue.whitespace => CrossChainAddressStatus.whitespace,
        CrossChainAddressIssue.liquid => CrossChainAddressStatus.liquid,
        CrossChainAddressIssue.empty => CrossChainAddressStatus.none,
        _ when severalCoins => CrossChainAddressStatus.chooseCoin,
        _ when fits.isNotEmpty => CrossChainAddressStatus.chooseNetwork,
        _ when otherCoin => CrossChainAddressStatus.otherCoin,
        _ when candidates.isNotEmpty =>
          CrossChainAddressStatus.unsupportedNetwork,
        _ => CrossChainAddressStatus.noMatch,
      };
    } else {
      status = switch (_rules.check(chosen.network, address)) {
        null => CrossChainAddressStatus.valid,
        CrossChainAddressIssue.empty => CrossChainAddressStatus.none,
        CrossChainAddressIssue.whitespace => CrossChainAddressStatus.whitespace,
        CrossChainAddressIssue.liquid => CrossChainAddressStatus.liquid,
        CrossChainAddressIssue.malformed => CrossChainAddressStatus.malformed,
        CrossChainAddressIssue.otherNetwork =>
          fits.isNotEmpty
              ? CrossChainAddressStatus.otherNetwork
              : otherCoin
              ? CrossChainAddressStatus.otherCoin
              : CrossChainAddressStatus.unsupportedNetwork,
      };
    }
    final suggest =
        status == CrossChainAddressStatus.chooseNetwork ||
        status == CrossChainAddressStatus.otherNetwork;
    state = state.copyWith(
      addressStatus: status,
      suggestedNetworks: suggest ? fits : const [],
    );
  }

  Future<void> _loadLimits() async {
    final network = state.network;
    if (network == null) return;
    final request = ++_limitsRequest;
    state = state.copyWith(limitsLoading: true, clearLimitsFailure: true);
    final result = await _repository
        .pairLimits(network: network.network, coin: network.coin)
        .run();
    if (!mounted || request != _limitsRequest) return;
    result.match(
      (failure) => state = state.copyWith(
        limitsLoading: false,
        limitsFailure: failure,
        clearLimits: true,
      ),
      (limits) {
        final min = _rules.parseUnits(limits.min);
        final max = _rules.parseUnits(limits.max);
        if (min == null || max == null || min > max) {
          // Limits the app cannot read are no limits it can check.
          state = state.copyWith(
            limitsLoading: false,
            limitsFailure: CrossChainFailure(
              CrossChainErrorCode.unexpected,
              rawMessage: 'unreadable limits',
            ),
            clearLimits: true,
          );
          return;
        }
        state = state.copyWith(
          limitsLoading: false,
          limits: limits,
          minUnits: min,
          maxUnits: max,
        );
      },
    );
  }

  // ─────────────────────────────────────────── quote

  /// True while the quote under review can still be sent.
  bool quoteIsFresh() {
    final cutoff = state.quoteCutoff;
    return state.quote != null &&
        !state.quoteUsed &&
        cutoff != null &&
        _now().isBefore(cutoff);
  }

  /// Asks for a quote of the form and moves to the review. A fresh, unused
  /// quote of the same route and amount is reused: a quote creates
  /// nothing, but SideShift counts them. A quote the wallet could not pay
  /// the fee of is asked again: the wallet may have L-BTC now.
  ///
  /// Returns true when a quote is ready for review.
  Future<bool> requestQuote() async {
    final network = state.network;
    final units = state.amountUnits;
    if (!state.canQuote || network == null || units == null) return false;

    final current = state.quote;
    if (current != null &&
        current.network == network.network &&
        current.coin == network.coin &&
        current.depositUnits == units &&
        !current.lacksFee &&
        quoteIsFresh()) {
      state = state.copyWith(
        phase: CrossChainSendPhase.review,
        clearFailure: true,
      );
      return true;
    }
    return _quote(network.network, network.coin, units);
  }

  /// Replaces the quote under review, expired or used, with a new one.
  Future<bool> refreshQuote() async {
    final quote = state.quote;
    if (state.phase != CrossChainSendPhase.review || quote == null) {
      return false;
    }
    return _quote(quote.network, quote.coin, quote.depositUnits);
  }

  Future<bool> _quote(
    CrossChainNetwork network,
    CrossChainCoin coin,
    int units,
  ) async {
    // The old quote stays on the review until a new one replaces it.
    final back = state.quote == null
        ? CrossChainSendPhase.editing
        : CrossChainSendPhase.review;
    state = state.copyWith(
      phase: CrossChainSendPhase.quoting,
      clearFailure: true,
    );
    final result = await _repository
        .sendQuote(network: network, amountUnits: units, coin: coin)
        .run();
    if (!mounted) return false;

    return result.match(
      (failure) {
        state = state.copyWith(phase: back, failure: failure);
        _learnFrom(failure);
        return false;
      },
      (quote) {
        // The review shows what the confirm sends. A quote for anything
        // other than the form is never offered.
        if (quote.network != network ||
            quote.coin != coin ||
            quote.depositUnits != units) {
          state = state.copyWith(
            phase: back,
            failure: const CrossChainFailure(
              CrossChainErrorCode.unexpected,
              rawMessage: 'the quote does not match the form',
            ),
          );
          return false;
        }
        final cutoff = quote.expiresAt.subtract(expirySafety);
        if (!_now().isBefore(cutoff)) {
          state = state.copyWith(
            phase: back,
            failure: const CrossChainFailure(CrossChainErrorCode.quoteExpired),
          );
          return false;
        }
        state = CrossChainSendState(
          networks: state.networks,
          coin: state.coin,
          network: state.network,
          address: state.address,
          addressStatus: state.addressStatus,
          suggestedNetworks: state.suggestedNetworks,
          amountText: state.amountText,
          amountUnits: state.amountUnits,
          balanceUnits: state.balanceUnits,
          limits: state.limits,
          minUnits: state.minUnits,
          maxUnits: state.maxUnits,
          quote: quote,
          quoteCutoff: cutoff,
          phase: CrossChainSendPhase.review,
        );
        return true;
      },
    );
  }

  /// Keeps what a refusal says about the route: that it is off, or its
  /// limit of this moment. The form then stops the next try by itself.
  void _learnFrom(CrossChainFailure failure) {
    if (failure.code == CrossChainErrorCode.pairNotAllowed) {
      return _dropRoute(failure);
    }
    final units = failure.limitUnits;
    if (units == null) return;
    state = switch (failure.code) {
      CrossChainErrorCode.belowMinimum => state.copyWith(minUnits: units),
      CrossChainErrorCode.aboveMaximum => state.copyWith(maxUnits: units),
      _ => state,
    };
  }

  /// Takes the chosen route out of the flow, quote included. The user picks
  /// another one: the app never does it for them.
  void _dropRoute(CrossChainFailure failure) {
    final refused = state.network;
    if (refused == null) return;
    // An answer of the limits of this route is dropped.
    _limitsRequest++;
    state = state.copyWith(
      networks: [
        for (final info in state.networks)
          if (info != refused) info,
      ],
      clearNetwork: true,
      phase: CrossChainSendPhase.editing,
      clearLimits: true,
      limitsLoading: false,
      clearLimitsFailure: true,
      clearQuote: true,
      failure: failure,
    );
    _checkAddress();
    _onRouteRefused?.call(refused);
  }

  // ─────────────────────────────────────────── send

  /// The request the confirm sends for the quote under review.
  CrossChainSendRequest? get request {
    final quote = state.quote;
    if (quote == null) return null;
    return CrossChainSendRequest(
      quoteId: quote.quoteId,
      network: quote.network,
      coin: quote.coin,
      destination: state.address,
      depositUnits: quote.depositUnits,
      maxFeeSat: maxFeeFor(quote.feeEstimateSat),
    );
  }

  /// Creates the transfer of the reviewed quote and pays its deposit.
  ///
  /// Returns true when the flow moves to its result: the deposit left, or
  /// the outcome is unknown. Returns false when nothing was sent; the
  /// review then shows why.
  Future<bool> confirm() async {
    if (_sending) return false;
    final request = this.request;
    if (state.phase != CrossChainSendPhase.review ||
        request == null ||
        state.quoteUsed) {
      return false;
    }
    // Without L-BTC for the fee there is nothing to sign: the review shows
    // the quote only. The core would refuse it too.
    if (state.quote?.lacksFee ?? false) {
      state = state.copyWith(
        failure: const CrossChainFailure(CrossChainErrorCode.insufficientFunds),
      );
      return false;
    }
    if (!quoteIsFresh()) {
      state = state.copyWith(
        failure: const CrossChainFailure(CrossChainErrorCode.quoteExpired),
      );
      return false;
    }

    _sending = true;
    state = state.copyWith(
      phase: CrossChainSendPhase.executing,
      clearFailure: true,
    );
    // Categories only: never the address, the amount or an id.
    final route = {'network': request.network.name, 'coin': request.coin.name};
    _track?.call(AnalyticsEvent('cross_chain_send_started', route));

    final Either<CrossChainFailure, CrossChainSendResult> outcome;
    try {
      outcome = await _repository.executeSend(request).run();
    } finally {
      _sending = false;
    }

    return outcome.match(
      (failure) {
        final unknown = _leavesOutcomeUnknown(failure.code);
        _track?.call(
          AnalyticsEvent('cross_chain_send_failed', {
            ...route,
            'error_code': unknown ? 'outcome_unknown' : 'unknown',
          }),
        );
        if (!mounted) return unknown;
        if (unknown) {
          state = state.copyWith(
            phase: CrossChainSendPhase.outcomeUnknown,
            failure: failure,
          );
          return true;
        }
        // Nothing was paid. The transfer of this quote may exist unpaid, so
        // a new try asks for a new quote.
        state = state.copyWith(
          phase: CrossChainSendPhase.review,
          quoteUsed: true,
          failure: failure,
        );
        _learnFrom(failure);
        return false;
      },
      (result) {
        // The core tracks the transfer from its creation; the live view
        // shows it at once, even when the screens are gone.
        _onTransfer?.call(result.transfer);
        final funded = _onFunded;
        if (funded != null) funded();
        _track?.call(
          result.outcomeUnknown
              ? AnalyticsEvent('cross_chain_send_failed', {
                  ...route,
                  'error_code': 'outcome_unknown',
                })
              : AnalyticsEvent('cross_chain_send_submission_succeeded', route),
        );
        if (!mounted) return true;
        state = state.copyWith(
          phase: result.outcomeUnknown
              ? CrossChainSendPhase.outcomeUnknown
              : CrossChainSendPhase.sent,
          result: result,
        );
        return true;
      },
    );
  }

  /// True when a failed send may still have created or paid a transfer.
  ///
  /// The core reports such a send as `outcome_unknown`. An error it did not
  /// classify ([CrossChainErrorCode.unexpected]) is treated the same way:
  /// trying again could pay twice.
  static bool _leavesOutcomeUnknown(CrossChainErrorCode code) =>
      code == CrossChainErrorCode.outcomeUnknown ||
      code == CrossChainErrorCode.unexpected;
}
