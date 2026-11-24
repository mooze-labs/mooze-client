import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/entities/pix_deposit_failure.dart';
import 'package:mooze_mobile/features/pix/receive_pix/domain/repositories/pix_repository.dart';
import 'package:mooze_mobile/features/pix/receive_pix/presentation/controllers/pix_deposit_controller.dart';
import 'package:mooze_mobile/shared/analytics/analytics.dart';
import 'package:mooze_mobile/shared/analytics/events.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

class _Repository extends Mock implements PixRepository {}

void main() {
  test(
    'PIX creation reports request outcome, not settlement, and keeps sensitive data local',
    () async {
      final repo = _Repository();
      final events = <AnalyticsEvent>[];
      final deposit = PixDeposit(
        depositId: 'private-id',
        pixKey: 'private-code',
        asset: Asset.depix,
        amountInCents: 1234,
        network: 'liquid',
        status: DepositStatus.pending,
        createdAt: DateTime(2026),
      );
      when(
        () => repo.newDeposit(
          1234,
          asset: Asset.depix,
          taxIdNumber: 'private-cpf',
        ),
      ).thenReturn(TaskEither.right(deposit));
      final controller = PixDepositController(repo, track: events.add);
      final task = controller.newDeposit(
        1234,
        Asset.depix,
        taxIdNumber: 'private-cpf',
      );
      expect(events, isEmpty); // Lazy tasks don't count until executed.
      final result = await task.run();
      expect(result.getRight().toNullable(), same(deposit));
      expect(events.map((e) => e.name), [
        'pix_request_started',
        'pix_request_created',
      ]);
      expect(events.map((e) => e.properties), [{}, {}]);

      when(
        () => repo.newDeposit(
          1234,
          asset: Asset.depix,
          taxIdNumber: 'private-cpf',
        ),
      ).thenReturn(
        TaskEither.left(const PixDepositFailure.failed('private server error')),
      );
      final failed = await controller
          .newDeposit(1234, Asset.depix, taxIdNumber: 'private-cpf')
          .run();
      expect(failed.getLeft().toNullable()?.message, 'private server error');
      expect(events.skip(2).map((e) => e.name), [
        'pix_request_started',
        'pix_request_failed',
      ]);
      expect(events.last.properties, isEmpty);
    },
  );

  group('a deposit request whose outcome is unknown', () {
    /// The events of one deposit request that ends with [failure].
    Future<List<AnalyticsEvent>> eventsOf(
      PixDepositFailure failure, {
      void Function(AnalyticsEvent)? track,
    }) async {
      final repo = _Repository();
      final events = <AnalyticsEvent>[];
      when(
        () => repo.newDeposit(
          1234,
          asset: Asset.depix,
          taxIdNumber: 'private-cpf',
        ),
      ).thenReturn(TaskEither.left(failure));
      await PixDepositController(
        repo,
        track: (event) {
          events.add(event);
          track?.call(event);
        },
      ).newDeposit(1234, Asset.depix, taxIdNumber: 'private-cpf').run();
      return events;
    }

    // The deposit may exist on the server: the request is not counted as
    // failed. Failures known to create nothing (a timeout before the
    // request left, an HTTP 500, 502 or 503) still are.
    test('has its own event instead of pix_request_failed', () async {
      final unknown = await eventsOf(
        const PixDepositFailure(
          PixDepositErrorCode.outcomeUnknown,
          message: 'pix deposit: timeout',
        ),
      );
      expect(unknown.map((e) => e.name), [
        'pix_request_started',
        'pix_deposit_outcome_unknown',
      ]);
      expect(unknown.last.properties, isEmpty);

      for (final failure in const [
        PixDepositFailure(PixDepositErrorCode.timeout),
        PixDepositFailure.failed('HTTP 500'),
        PixDepositFailure.failed('HTTP 502'),
        PixDepositFailure.failed('HTTP 503'),
      ]) {
        expect((await eventsOf(failure)).map((e) => e.name), [
          'pix_request_started',
          'pix_request_failed',
        ], reason: '$failure');
      }
    });

    test('reaches the sink through the analytics controller with no '
        'amount, address, key or txid', () async {
      final sink = _RecordingSink();
      final analytics = AnalyticsController(
        configured: true,
        store: _Consent(),
        load: (_) async => sink,
      );
      await analytics.setEnabled(true);

      await eventsOf(
        const PixDepositFailure(
          PixDepositErrorCode.outcomeUnknown,
          message: 'pix deposit: timeout for private-address, private-key',
        ),
        // The properties a careless caller could add: the controller drops
        // them all.
        track: (event) => analytics.track(
          AnalyticsEvent(event.name, const {
            'amount': 1234,
            'address': 'private-address',
            'pix_key': 'private-key',
            'txid': 'private-txid',
          }),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(sink.events.map((e) => e.name), [
        'pix_request_started',
        'pix_deposit_outcome_unknown',
      ]);
      expect(sink.events.map((e) => e.properties), everyElement(isEmpty));
    });
  });
}

class _Consent implements ConsentStore {
  bool enabled = false;
  @override
  bool read() => enabled;
  @override
  Future<void> write(bool value) async => enabled = value;
}

class _RecordingSink implements AnalyticsSink {
  final events = <AnalyticsEvent>[];
  @override
  Future<void> capture(AnalyticsEvent event) async => events.add(event);
  @override
  Future<void> stop() async {}
}
