import 'dart:async';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/analytics/product_flows.dart';

import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import 'package:mooze_mobile/infra/core/core_sync_helpers.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/logging/caught_error_log.dart';
import 'package:mooze_mobile/shared/platform/broadcast_background_task.dart';

import '../../domain/entities/swap_failure.dart';
import '../../domain/repositories/swap_repository.dart';
import '../mappers/core_swap_mapper.dart';
import '../models.dart';
import '../services/core_sideswap_session.dart';

/// [SwapRepository] backed by the mooze-core SideSwap client.
///
/// The repository listens to `sideswapEvents` while it lives and forwards
/// the quotes to [quoteStream]. After a `disconnected` event, the core
/// reconnects and this class starts the last quote again, as the Dart
/// `SideswapService` did. [dispose] stops the quote and the event stream,
/// but keeps the connection open, because the peg tracker shares it.
class CoreSwapRepository implements SwapRepository {
  CoreSwapRepository({
    required CoreSideswapSession session,
    void Function(AnalyticsEvent)? track,
    BroadcastBackgroundTask? backgroundTask,
  })  : _session = session,
        _track = track ?? ((_) {}),
        _backgroundTask = backgroundTask ?? BroadcastBackgroundTask.instance;

  static const _tag = 'CoreSwapRepository';

  final void Function(AnalyticsEvent) _track;

  /// Keeps iOS from suspending the app while a swap is signed and sent.
  final BroadcastBackgroundTask _backgroundTask;

  final CoreSideswapSession _session;
  final _quotes = StreamController<QuoteResponse>.broadcast();
  List<SideswapMarket> _cachedMarkets = [];

  StreamSubscription<SideSwapEventDto>? _events;
  Future<void>? _eventsOpening;
  ({String send, String receive, BigInt amount})? _activeQuote;
  bool _disposed = false;

  @override
  TaskEither<String, List<SideswapAsset>> getAssets() => _guard((core) async {
        final list = await core.sideswapAssets();
        return list.map(sideswapAssetFromDto).toList(growable: false);
      });

  @override
  TaskEither<String, List<SideswapMarket>> getMarkets() => _guard((core) async {
        final list = await core.sideswapMarkets();
        _cachedMarkets = list.map(sideswapMarketFromDto).toList();
        return _cachedMarkets;
      });

  @override
  ({
    String baseAsset,
    String quoteAsset,
    SwapDirection direction,
    String assetType,
  })?
  normalizeSwapParams({
    required String sendAsset,
    required String receiveAsset,
  }) {
    final direct = _cachedMarkets.any(
      (m) => m.baseAssetId == sendAsset && m.quoteAssetId == receiveAsset,
    );
    if (direct) {
      return (
        baseAsset: sendAsset,
        quoteAsset: receiveAsset,
        direction: SwapDirection.sell,
        assetType: 'Base',
      );
    }
    final inverse = _cachedMarkets.any(
      (m) => m.baseAssetId == receiveAsset && m.quoteAssetId == sendAsset,
    );
    if (inverse) {
      return (
        baseAsset: receiveAsset,
        quoteAsset: sendAsset,
        direction: SwapDirection.sell,
        assetType: 'Quote',
      );
    }
    return null;
  }

  @override
  Future<Either<String, Stream<QuoteResponse>>> startQuote({
    required String sendAsset,
    required String receiveAsset,
    required BigInt amount,
  }) async {
    if (_disposed) return left('Swap encerrado');
    _activeQuote = (send: sendAsset, receive: receiveAsset, amount: amount);
    final result = await _start(_activeQuote!).run();
    return result.map((_) => _quotes.stream);
  }

  @override
  Stream<QuoteResponse> get quoteStream => _quotes.stream;

  @override
  void stopQuote() {
    _activeQuote = null;
    unawaited(
      _session.core
          .then((core) => core.sideswapStopQuote())
          .catchError((Object e, StackTrace st) {
            // The quote is no longer shown: a late one is dropped.
            AppLoggerService().caught(_tag, 'quote not stopped', e,
                stackTrace: st, level: LogLevel.debug);
          }),
    );
  }

  @override
  Future<void> forceReconnect() async {
    if (_disposed) return;
    final core = await _session.core;
    await _closeEvents();
    await core.sideswapDisconnect();
    await _session.connected();
    await _ensureEvents();
  }

  @override
  TaskEither<SwapFailure, String> executeSwap(int quoteId) {
    return TaskEither(() => trackOperation(
      track: _track,
      started: const AnalyticsEvent('swap_started', {'swap_type': 'liquid'}),
      failed: const AnalyticsEvent('swap_failed', {'swap_type': 'liquid'}),
      outcome: (value) => AnalyticsEvent(value.isRight() ? 'swap_submission_succeeded' : 'swap_failed', const {'swap_type': 'liquid'}),
      run: () => _executeSwap(quoteId),
    ));
  }

  Future<Either<SwapFailure, String>> _executeSwap(int quoteId) async {
    final MoozeCore core;
    try {
      core = await _session.connected();
    } catch (e) {
      return left(SwapFailure(e is StateError ? e.message : coreErrorMessage(e)));
    }
    try {
      return right(
        await LiquidSpendCoordinator.instance.protect(
          'sideswap:assetSwap',
          // From the lock on: the core signs, journals and sends.
          () => _backgroundTask.run(
            'sideswap:assetSwap',
            () => core.sideswapExecuteSwap(quoteId: BigInt.from(quoteId)),
          ),
        ),
      );
    } on LiquidSpendLockTimeout catch (e) {
      // The lock was never taken: nothing was signed.
      return left(SwapFailure(e.toString()));
    } on CoreError catch (e) {
      return left(
        SwapFailure(
          coreErrorMessage(e),
          outcomeUnknown: e.kind == CoreErrorKind.submissionUnknown,
        ),
      );
    } catch (e) {
      // Thrown once the core call started, a Dart timeout among them: the
      // swap may have gone out.
      return left(SwapFailure(coreErrorMessage(e), outcomeUnknown: true));
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _activeQuote = null;
    unawaited(_closeEvents());
    unawaited(
      _session.core.then((core) async {
        await core.sideswapStopQuote();
        await core.sideswapCloseEvents();
      }).catchError((Object e, StackTrace st) {
        // Disposed: nothing reads the stream any more.
        AppLoggerService().caught(_tag, 'quote stream not closed', e,
            stackTrace: st, level: LogLevel.debug);
      }),
    );
    _quotes.close();
  }

  /// Opens the event stream once. Quotes need it.
  Future<void> _ensureEvents() {
    if (_disposed || _events != null) return Future.value();
    return _eventsOpening ??= _openEvents().whenComplete(
      () => _eventsOpening = null,
    );
  }

  Future<void> _openEvents() async {
    final core = await _session.connected();
    if (_disposed || _events != null) return;
    _events = core.sideswapEvents().listen(
      _onEvent,
      onError: (Object e, StackTrace st) {
        // The stream stays open; the quote timers show a stall.
        AppLoggerService().caught(_tag, 'swap event error', e, stackTrace: st);
      },
      onDone: () => _events = null,
    );
  }

  Future<void> _closeEvents() async {
    final events = _events;
    _events = null;
    await events?.cancel();
  }

  void _onEvent(SideSwapEventDto event) {
    if (_disposed) return;
    switch (event.kind) {
      case SideSwapEventKind.quote:
        final quote = event.quote;
        if (quote != null && !_quotes.isClosed) {
          _quotes.add(quoteResponseFromDto(quote));
        }
      case SideSwapEventKind.disconnected:
        _restartActiveQuote();
      case SideSwapEventKind.closed:
        // The core driver stopped. The next quote opens a new stream.
        _events = null;
      case SideSwapEventKind.pegInWalletBalance:
      case SideSwapEventKind.pegOutWalletBalance:
        break;
    }
  }

  /// The core reconnects after a drop, but the server forgets the quote
  /// subscription. Starts the last quote again.
  void _restartActiveQuote() {
    final active = _activeQuote;
    if (active == null) return;
    unawaited(
      _start(active).run().then((result) {
        result.match(
          // The screen's quote timers offer a manual retry.
          (err) => AppLoggerService().caught(
              _tag, 'quote not restarted after a drop', err),
          (_) {},
        );
      }),
    );
  }

  TaskEither<String, Unit> _start(
    ({String send, String receive, BigInt amount}) intent,
  ) =>
      _guard((core) async {
        await _ensureEvents();
        final started = await core.sideswapStartQuote(
          sendAssetId: intent.send,
          receiveAssetId: intent.receive,
          amount: intent.amount,
        );
        if (!started.started) {
          throw StateError('Outra cotação está em andamento. Tente novamente.');
        }
        return unit;
      });

  TaskEither<String, T> _guard<T>(Future<T> Function(MoozeCore core) body) =>
      TaskEither.tryCatch(
        () async => body(await _session.connected()),
        (e, _) => e is StateError ? e.message : coreErrorMessage(e),
      );
}
