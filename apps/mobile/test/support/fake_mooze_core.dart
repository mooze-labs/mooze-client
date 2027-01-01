import 'dart:async';

import 'package:mooze_core_bridge/mooze_core_bridge.dart';

/// One call that reached a [FakeMoozeCore].
class CoreCall {
  CoreCall(this.member, Invocation invocation)
    : positional = List.unmodifiable(invocation.positionalArguments),
      named = Map.unmodifiable({
        for (final e in invocation.namedArguments.entries)
          symbolName(e.key): e.value,
      });

  final Symbol member;
  final List<Object?> positional;
  final Map<String, Object?> named;

  String get name => symbolName(member);

  /// The named argument [key], as the bridge passes every argument.
  T arg<T>(String key) => named[key] as T;

  @override
  String toString() => '$name($named)';
}

/// The text of [symbol], as `#bitcoinPrepareSend` → `bitcoinPrepareSend`.
String symbolName(Symbol symbol) {
  final text = symbol.toString();
  const prefix = 'Symbol("';
  return text.startsWith(prefix)
      ? text.substring(prefix.length, text.length - 2)
      : text;
}

/// A call to a member that the test did not script.
class UnscriptedCoreCall implements Exception {
  UnscriptedCoreCall(this.call);
  final CoreCall call;

  @override
  String toString() => 'FakeMoozeCore: ${call.name} was not scripted';
}

/// The calls to one member, held open until the test settles them.
///
/// It stands for a network call that has not answered yet: a broadcast in
/// flight, a swap being signed, a peg order being created.
class HeldCalls<T> {
  final _waiting = <Completer<T>>[];
  final _arrived = Completer<void>();

  /// Completes once the first call is held.
  Future<void> get arrived => _arrived.future;

  /// Calls still waiting for an answer.
  int get waiting => _waiting.length;

  Future<T> _hold() {
    final c = Completer<T>();
    _waiting.add(c);
    if (!_arrived.isCompleted) _arrived.complete();
    return c.future;
  }

  /// Answers every waiting call with [value].
  void release(T value) {
    for (final c in _take()) {
      c.complete(value);
    }
  }

  /// Fails every waiting call with a [CoreError] of [kind].
  void fail(CoreErrorKind kind, [String? message]) =>
      throwError(coreError(kind, message));

  /// Fails every waiting call with [error].
  void throwError(Object error) {
    for (final c in _take()) {
      c.completeError(error);
    }
  }

  List<Completer<T>> _take() {
    final taken = List.of(_waiting);
    _waiting.clear();
    return taken;
  }
}

/// The [CoreError] the bridge throws for [kind].
CoreError coreError(CoreErrorKind kind, [String? message]) =>
    CoreError(kind: kind, message: message ?? 'scripted ${kind.name}');

typedef _Answer = Object? Function(CoreCall call);

/// [MoozeCore] without the native library, for the money-flow tests.
///
/// Every member answers as the test scripts it: a value, a [CoreError] of
/// any [CoreErrorKind], any other error, or a call held open until the
/// test releases it. A member answers its one-shot scripts first, in
/// order, then its standing script. A member with no script fails with
/// [UnscriptedCoreCall], so a test never passes on an answer it did not
/// choose. Every call is recorded.
///
/// The future of an answer has the member's return type, which the bridge
/// declares: script `bitcoinTakeEvents` with `<TransactionEventDto>[]`,
/// not `[]`.
class FakeMoozeCore implements MoozeCore {
  final _once = <Symbol, List<_Answer>>{};
  final _standing = <Symbol, _Answer>{};

  /// Every call, in order.
  final List<CoreCall> calls = [];

  /// Calls to members with no script.
  final List<CoreCall> unscripted = [];

  bool _disposed = false;

  /// How far the first sync of each chain is, while the test has one run.
  final Map<ChainDto, SyncProgressDto> firstSyncs = {};

  @override
  SyncProgressDto? syncProgress({required ChainDto chain}) => firstSyncs[chain];

  void _script(Symbol member, _Answer answer, {required bool once}) {
    if (once) {
      (_once[member] ??= []).add(answer);
    } else {
      _standing[member] = answer;
    }
  }

  /// [member] answers with what [body] returns or throws.
  void answer<T>(
    Symbol member,
    FutureOr<T> Function(CoreCall call) body, {
    bool once = false,
  }) => _script(member, (c) => Future<T>.sync(() => body(c)), once: once);

  /// [member] answers [value].
  void returns<T>(Symbol member, T value, {bool once = false}) =>
      answer<T>(member, (_) => value, once: once);

  /// [member] fails with a [CoreError] of [kind], as the bridge throws it.
  void fails(
    Symbol member,
    CoreErrorKind kind, {
    String? message,
    bool once = false,
  }) => throws(member, coreError(kind, message), once: once);

  /// [member] fails with [error].
  void throws(Symbol member, Object error, {bool once = false}) =>
      _script(member, (_) => Future<Never>.error(error), once: once);

  /// Calls to [member] wait until the test settles them on the returned
  /// [HeldCalls].
  HeldCalls<T> hold<T>(Symbol member, {bool once = false}) {
    final held = HeldCalls<T>();
    _script(member, (_) => held._hold(), once: once);
    return held;
  }

  /// [member] returns [stream], for the members that return a stream.
  void streams<T>(Symbol member, Stream<T> Function(CoreCall call) stream) =>
      _script(member, stream, once: false);

  /// The calls to [member], in order.
  List<CoreCall> callsTo(Symbol member) =>
      calls.where((c) => c.member == member).toList();

  /// How many times [member] was called.
  int count(Symbol member) => callsTo(member).length;

  /// Scripts a wallet that connects, syncs and holds nothing, on both
  /// chains. Members the test already scripted keep their scripts.
  void scriptEmptyWallet() {
    void standing<T>(Symbol member, T value) {
      if (!_standing.containsKey(member)) returns<T>(member, value);
    }

    for (final m in const [
      #bitcoinConnect,
      #bitcoinDisconnect,
      #liquidConnect,
      #liquidDisconnect,
    ]) {
      if (!_standing.containsKey(m)) answer<void>(m, (_) {});
    }
    standing(#bitcoinSync, _sync(ChainDto.bitcoin));
    standing(#liquidSync, _sync(ChainDto.liquid));
    standing(#bitcoinTakeEvents, const <TransactionEventDto>[]);
    standing(#liquidTakeEvents, const <TransactionEventDto>[]);
    standing(#bitcoinTransactions, const <TransactionDto>[]);
    standing(#liquidTransactions, const <TransactionDto>[]);
    standing(#bitcoinBalance, _emptyBalance);
    standing(#liquidBalance, _emptyBalance);
    standing(#bitcoinBlockHeight, 900000);
    // The journal of outgoing operations: empty, nothing blocks.
    standing(#opsList, const <OutgoingOperationDto>[]);
    standing<OutgoingOperationDto?>(#opsBlocking, null);
    standing(#opsUnreadableCount, 0);
    if (!_standing.containsKey(#opsRecordSync)) {
      answer<void>(#opsRecordSync, (_) {});
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final call = CoreCall(invocation.memberName, invocation);
    calls.add(call);
    final queued = _once[call.member];
    final answer = (queued != null && queued.isNotEmpty)
        ? queued.removeAt(0)
        : _standing[call.member];
    if (answer == null) {
      unscripted.add(call);
      return Future<Never>.error(UnscriptedCoreCall(call));
    }
    return answer(call);
  }

  @override
  void dispose() => _disposed = true;

  @override
  bool get isDisposed => _disposed;
}

SyncOutcomeDto _sync(ChainDto chain) => SyncOutcomeDto(
  chain: chain,
  fetched: 0,
  changed: 0,
  durationMs: BigInt.from(1),
);

final _emptyBalance = BalanceDto(assets: const [], snapshotAtMs: BigInt.zero);
