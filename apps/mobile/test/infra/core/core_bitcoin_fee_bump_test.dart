import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/fee_bump.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/domain/events/transaction_event.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/infra/core/core_bitcoin_wallet_service.dart';
import 'package:mooze_mobile/infra/core/core_dto_mapper.dart';

import 'core_test_fixtures.dart';

class _MockCore extends Mock implements MoozeCore {}

const _creds = WalletCredentials(
  mnemonic:
      'abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon abandon about',
  network: AppNetwork.mainnet,
);

FeeBumpQuoteDto _quote() => FeeBumpQuoteDto(
  txid: 'original',
  destination: 'bc1qpayee',
  amountSat: BigInt.from(30000),
  feeSat: BigInt.from(282),
  vsize: BigInt.from(141),
  feeRateSatPerVbyte: 2,
  minFeeRateSatPerVbyte: 3,
  changeSat: BigInt.from(69718),
  maxFeeRateSatPerVbyte: 499.1,
);

FeeBumpDraftDto _draft() => FeeBumpDraftDto(
  draftId: 'bump-draft',
  replacesTxid: 'original',
  destination: 'bc1qpayee',
  amountSat: BigInt.from(30000),
  originalFeeSat: BigInt.from(282),
  feeSat: BigInt.from(705),
  feeRateSatPerVbyte: 5,
  inputs: const ['coin:0'],
  expiresAtMs: BigInt.from(600000),
);

CoreError _refused(String reason) => CoreError(
  kind: CoreErrorKind.feeBumpRefused,
  message: 'fee bump refused: $reason',
);

void main() {
  late _MockCore core;
  late CoreBitcoinWalletService service;

  setUp(() async {
    core = _MockCore();
    service = CoreBitcoinWalletService(
      core: core,
      logger: MemoryLogger(),
      clock: FixedClock(),
    );
    when(
      () => core.bitcoinConnect(mnemonic: any(named: 'mnemonic')),
    ).thenAnswer((_) async {});
    when(() => core.bitcoinDisconnect()).thenAnswer((_) async {});
    when(() => core.bitcoinTakeEvents()).thenAnswer((_) async => []);
    await service.connect(_creds);
  });

  tearDown(() => service.dispose());

  test('a quote reads what the bump starts from', () async {
    when(
      () => core.bitcoinFeeBumpQuote(txid: any(named: 'txid')),
    ).thenAnswer((_) async => _quote());

    final quote = (await service.feeBumpQuote(
      'original',
    )).getOrElse((f) => throw StateError(f.message));

    expect(quote.txid, 'original');
    expect((quote.amountSat, quote.feeSat, quote.vsize), (30000, 282, 141));
    expect(quote.feeRateSatPerVByte, 2);
    expect(quote.minFeeRateSatPerVByte, 3);
    expect((quote.changeSat, quote.maxFeeRateSatPerVByte), (69718, 499.1));
    expect(quote.canBump, isTrue);
    verify(() => core.bitcoinFeeBumpQuote(txid: 'original')).called(1);
  });

  // The screens tell why from the failure: each reason has its own text.
  test('a refused bump is typed, with its reason', () async {
    when(
      () => core.bitcoinFeeBumpQuote(txid: any(named: 'txid')),
    ).thenThrow(_refused('not_replaceable'));
    when(
      () => core.bitcoinPrepareFeeBump(
        txid: any(named: 'txid'),
        feeRateSatPerVbyte: any(named: 'feeRateSatPerVbyte'),
      ),
    ).thenThrow(_refused('change_too_small'));

    final quote = (await service.feeBumpQuote(
      'original',
    )).getLeft().toNullable()!;
    final prepare = (await service.prepareFeeBump(
      'original',
      40,
    )).getLeft().toNullable()!;

    expect(quote.kind, ServiceFailureKind.feeBumpRefused);
    expect(quote.feeBumpRefusal, FeeBumpRefusal.notReplaceable);
    expect(prepare.kind, ServiceFailureKind.feeBumpRefused);
    expect(prepare.feeBumpRefusal, FeeBumpRefusal.changeTooSmall);
  });

  test('a review sends the rate and reads the bump the core built', () async {
    when(
      () => core.bitcoinPrepareFeeBump(
        txid: any(named: 'txid'),
        feeRateSatPerVbyte: any(named: 'feeRateSatPerVbyte'),
      ),
    ).thenAnswer((_) async => _draft());

    final draft = (await service.prepareFeeBump(
      'original',
      5,
    )).getOrElse((f) => throw StateError(f.message));

    expect(draft.draftId, 'bump-draft');
    expect(draft.replacesTxid, 'original');
    expect(
      (draft.amountSat, draft.feeSat, draft.extraFeeSat),
      (30000, 705, 423),
    );
    expect(draft.inputs, ['coin:0']);
    verify(
      () => core.bitcoinPrepareFeeBump(txid: 'original', feeRateSatPerVbyte: 5),
    ).called(1);
  });

  // The new send and the replaced one reach the store at once, so the
  // history never shows two pending sends of one payment.
  test('a confirmed bump emits the new send and the replaced one', () async {
    final bump = txDto(
      id: 'bump',
      direction: DirectionDto.outgoing,
      source: SourceDto.bdk,
      amountSat: 30000,
      feeSat: 705,
    );
    when(
      () => core.bitcoinConfirmFeeBump(draftId: any(named: 'draftId')),
    ).thenAnswer(
      (_) async => BroadcastResultDto(
        chain: ChainDto.bitcoin,
        txId: 'bump',
        transaction: bump,
        feePaidSat: BigInt.from(705),
      ),
    );
    when(() => core.bitcoinTakeEvents()).thenAnswer(
      (_) async => [
        createdEvent(bump),
        TransactionEventDto(
          kind: TransactionEventKindDto.statusChanged,
          transaction: txDto(
            id: 'original',
            direction: DirectionDto.outgoing,
            status: StatusDto.replaced,
          ),
          observedAtMs: BigInt.from(1),
          previousStatus: StatusDto.pending,
          previousConfirmations: 0,
        ),
      ],
    );
    final events = <TransactionEvent>[];
    final sub = service.transactions.listen(events.add);

    final result = (await service.confirmFeeBump(
      'bump-draft',
    )).getOrElse((f) => throw StateError(f.message));
    await Future<void>.delayed(Duration.zero);

    expect((result.txId, result.feePaidSat), ('bump', 705));
    expect(events.map((e) => (e.transaction.id, e.transaction.status)), [
      ('bump', TransactionStatus.pending),
      ('original', TransactionStatus.replaced),
    ]);
    verify(() => core.bitcoinConfirmFeeBump(draftId: 'bump-draft')).called(1);
    await sub.cancel();
  });

  test('an unknown broadcast of a bump is never a plain failure', () async {
    when(
      () => core.bitcoinConfirmFeeBump(draftId: any(named: 'draftId')),
    ).thenThrow(
      const CoreError(
        kind: CoreErrorKind.submissionUnknown,
        message: 'submission outcome unknown on Bitcoin: reset',
      ),
    );

    final failure = (await service.confirmFeeBump(
      'bump-draft',
    )).getLeft().toNullable()!;

    expect(failure.kind, ServiceFailureKind.submissionUnknown);
  });

  test('nothing reaches the core before the wallet connects', () async {
    final idle = CoreBitcoinWalletService(
      core: core,
      logger: MemoryLogger(),
      clock: FixedClock(),
    );
    final results = [
      await idle.feeBumpQuote('original'),
      await idle.prepareFeeBump('original', 5),
      await idle.confirmFeeBump('bump-draft'),
    ];
    for (final r in results) {
      expect(r.getLeft().toNullable()?.message, 'not connected');
    }
    verifyNever(() => core.bitcoinFeeBumpQuote(txid: any(named: 'txid')));
    verifyNever(
      () => core.bitcoinConfirmFeeBump(draftId: any(named: 'draftId')),
    );
    await idle.dispose();
  });

  test('every reason code reads as its refusal', () {
    const codes = {
      'not_found': FeeBumpRefusal.notFound,
      'confirmed': FeeBumpRefusal.confirmed,
      'not_replaceable': FeeBumpRefusal.notReplaceable,
      'not_outgoing': FeeBumpRefusal.notOutgoing,
      'peg_funding': FeeBumpRefusal.pegFunding,
      'sideshift_deposit': FeeBumpRefusal.sideshiftDeposit,
      'has_descendants': FeeBumpRefusal.hasDescendants,
      'operation_pending': FeeBumpRefusal.operationPending,
      'no_change': FeeBumpRefusal.noChange,
      'change_too_small': FeeBumpRefusal.changeTooSmall,
      'rate_too_low': FeeBumpRefusal.rateTooLow,
      'something_new': FeeBumpRefusal.other,
    };
    for (final MapEntry(key: code, value: refusal) in codes.entries) {
      expect(
        feeBumpRefusalFromCoreError(_refused(code)),
        refusal,
        reason: code,
      );
    }
    expect(
      feeBumpRefusalFromCoreError(
        const CoreError(kind: CoreErrorKind.feeBumpRefused, message: 'odd'),
      ),
      FeeBumpRefusal.other,
    );
    expect(statusFromDto(StatusDto.replaced), TransactionStatus.replaced);
    expect(statusToDto(TransactionStatus.replaced), StatusDto.replaced);
  });
}
