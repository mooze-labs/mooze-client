import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/domain/entities/balance.dart';
import 'package:mooze_mobile/domain/entities/broadcast_result.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/fee_estimate.dart';
import 'package:mooze_mobile/domain/entities/payjoin_refusal.dart';
import 'package:mooze_mobile/domain/entities/send_draft.dart';
import 'package:mooze_mobile/domain/entities/send_request.dart';
import 'package:mooze_mobile/domain/entities/transaction.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/liquid_wallet_service.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/liquid_pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_hub_failure.dart';
import 'package:mooze_mobile/features/pix/hub/domain/repositories/pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

/// Liquid service that answers the calls of the adapter only.
class _FakeLiquid implements LiquidWalletService {
  _FakeLiquid(this.coordinator);

  final LiquidSpendCoordinator coordinator;

  final List<SendRequest> requests = [];

  /// The drafts signed, by id.
  final List<String> signed = [];

  /// The holder of the Liquid spend lock when each draft was signed.
  final List<String?> holders = [];

  Either<ServiceFailure, SendDraft> Function(SendRequest request) onPrepare =
      (request) => Right(
        SendDraft(
          draftId: 'draft-1',
          chain: ChainId.liquid,
          destination: request.destination,
          assetId: request.assetId,
          amountSat: BigInt.from(request.amountSat),
          feeSat: BigInt.from(152),
          drain: false,
          inputs: const ['coin:0'],
          expiresAt: DateTime.utc(2100),
        ),
      );

  Either<ServiceFailure, BroadcastResult> sendResult = Right(
    BroadcastResult(
      chain: ChainId.liquid,
      txId: 'txid-1',
      feePaidSat: 152,
      transaction: Transaction(
        id: 'txid-1',
        chain: ChainId.liquid,
        direction: TransactionDirection.outgoing,
        status: TransactionStatus.pending,
        amountSat: 4689000000,
        feeSat: 152,
        timestamp: DateTime.utc(2026, 10, 24, 12),
      ),
    ),
  );
  Either<ServiceFailure, FeeEstimate> estimateResult = const Right(
    FeeEstimate(
      chain: ChainId.liquid,
      priority: FeePriority.medium,
      absoluteFeeSat: 152,
    ),
  );
  bool throwOnSend = false;

  /// A PayJoin, refused by default: SideSwap takes no fee in the asset.
  Either<ServiceFailure, SendDraft> Function(SendRequest request)
  onPreparePayjoin = (request) =>
      Left(_refused(PayjoinRefusal.assetNotOffered));

  final List<SendRequest> payjoinRequests = [];

  @override
  Future<Either<ServiceFailure, SendDraft>> preparePayjoinSendDraft(
    SendRequest request,
  ) async {
    payjoinRequests.add(request);
    return onPreparePayjoin(request);
  }

  @override
  Future<Either<ServiceFailure, SendDraft>> prepareSendDraft(
    SendRequest request,
  ) async {
    requests.add(request);
    return onPrepare(request);
  }

  /// The Pix withdrawal signs its draft as one, apart from a payment:
  /// [sendDraft] reaches [noSuchMethod].
  @override
  Future<Either<ServiceFailure, BroadcastResult>> sendPixWithdrawalDraft(
    String draftId,
  ) async {
    signed.add(draftId);
    holders.add(coordinator.currentHolder);
    if (throwOnSend) throw StateError('bridge crashed');
    return sendResult;
  }

  @override
  Future<Either<ServiceFailure, FeeEstimate>> estimateFee(
    SendRequest request,
  ) async {
    requests.add(request);
    return estimateResult;
  }

  @override
  Future<Either<ServiceFailure, Balance>> getBalance() async => Right(
    Balance(
      assets: const [
        AssetBalance(
          chain: ChainId.liquid,
          amountSat: 5000,
          assetId: lbtcAssetId,
        ),
        AssetBalance(
          chain: ChainId.liquid,
          amountSat: 12300000000,
          assetId: depixAssetId,
        ),
      ],
      snapshotAt: DateTime.utc(2026, 10, 24),
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ServiceFailure _failure(
  String message, [
  ServiceFailureKind kind = ServiceFailureKind.general,
]) => ServiceFailure(message, chain: ChainId.liquid, kind: kind);

/// The core refusing a PayJoin for [refusal].
ServiceFailure _refused(PayjoinRefusal refusal) => ServiceFailure(
  'payjoin refused: ${refusal.name}',
  chain: ChainId.liquid,
  kind: ServiceFailureKind.payjoinRejected,
  payjoinRefusal: refusal,
);

const _noLbtc = 'insufficient L-BTC for fees: missing 120 sats';

/// The PayJoin draft of [request]: SideSwap's L-BTC pays the 46 sats of the
/// network fee, for 0.5 DePix.
SendDraft _payjoinDraft(SendRequest request) => SendDraft(
  draftId: 'payjoin-1',
  chain: ChainId.liquid,
  destination: request.destination,
  assetId: request.assetId,
  amountSat: BigInt.from(request.amountSat),
  feeSat: BigInt.from(46),
  drain: false,
  inputs: const ['coin:0'],
  expiresAt: DateTime.utc(2100),
  feeAssetId: request.assetId,
  assetFeeSat: BigInt.from(50000000),
);

const _draft = PixFundingDraft(
  id: 'draft-1',
  address: 'lq1qqdeposit',
  amountSats: 4689000000,
  networkFeeSats: 152,
);

void main() {
  late LiquidSpendCoordinator coordinator;
  late _FakeLiquid liquid;
  late LiquidPixWithdrawalWallet wallet;

  setUp(() {
    coordinator = LiquidSpendCoordinator();
    liquid = _FakeLiquid(coordinator);
    wallet = LiquidPixWithdrawalWallet(liquid, coordinator: coordinator);
  });

  test('builds the deposit for review: exactly the amount, as DePix, to '
      'the address', () async {
    final built = await wallet.prepareFunding(
      address: 'lq1qqdeposit',
      amountSats: 4689000000,
    );

    final draft = built.getRight().toNullable()!;
    expect(draft.id, 'draft-1');
    expect(draft.address, 'lq1qqdeposit');
    expect(draft.amountSats, 4689000000);
    expect(draft.networkFeeSats, 152);
    final request = liquid.requests.single;
    expect(request.chain, ChainId.liquid);
    expect(request.destination, 'lq1qqdeposit');
    expect(request.amountSat, 4689000000);
    expect(request.assetId, depixAssetId);
    expect(request.drain, isFalse);
    expect(request.subtractFeeFromAmount, isFalse);
    expect(liquid.signed, isEmpty);
  });

  test('a build that fails names the reason', () async {
    liquid.onPrepare = (_) =>
        Left(_failure('insufficient L-BTC for fees: missing 120 sats'));

    final built = await wallet.prepareFunding(address: 'lq1qq', amountSats: 1);

    expect(
      built.getLeft().toNullable()?.code,
      PixHubErrorCode.insufficientFeeAsset,
    );
  });

  group('without L-BTC for the fee', () {
    setUp(() {
      liquid.onPrepare = (_) => Left(_failure(_noLbtc));
      liquid.estimateResult = Left(_failure(_noLbtc));
    });

    test('the deposit is built as a PayJoin, its fee paid in DePix', () async {
      liquid.onPreparePayjoin = (r) => Right(_payjoinDraft(r));

      final built = await wallet.prepareFunding(
        address: 'lq1qq',
        amountSats: 4689000000,
      );

      final draft = built.toNullable()!;
      expect(draft.id, 'payjoin-1');
      expect((draft.amountSats, draft.networkFeeSats), (4689000000, 0));
      expect(draft.depixFeeSats, 50000000);
      expect(draft.paysFeeInDepix, isTrue);
      final asked = liquid.payjoinRequests.single;
      expect((asked.destination, asked.amountSat), ('lq1qq', 4689000000));
      expect(asked.assetId, depixAssetId);
    });

    test(
      'the early check passes through a PayJoin, with no L-BTC fee',
      () async {
        liquid.onPreparePayjoin = (r) => Right(_payjoinDraft(r));

        final fee = await wallet.estimateNetworkFeeSats(
          address: 'lq1qq',
          amountSats: 1,
        );

        expect(fee, const Right<PixHubFailure, int>(0));
      },
    );

    test('DePix that does not cover the deposit and the fee reads as '
        'insufficient funds', () async {
      liquid.onPreparePayjoin = (_) =>
          Left(_refused(PayjoinRefusal.insufficientAsset));

      final built = await wallet.prepareFunding(
        address: 'lq1qq',
        amountSats: 1,
      );

      expect(
        built.getLeft().toNullable()?.code,
        PixHubErrorCode.insufficientFunds,
      );
    });

    test('a PayJoin that cannot help still asks for L-BTC', () async {
      for (final refusal in [
        PayjoinRefusal.assetNotOffered,
        PayjoinRefusal.feeAboveCap,
        PayjoinRefusal.other,
      ]) {
        liquid.onPreparePayjoin = (_) => Left(_refused(refusal));
        final built = await wallet.prepareFunding(
          address: 'lq1qq',
          amountSats: 1,
        );
        expect(
          built.getLeft().toNullable()?.code,
          PixHubErrorCode.insufficientFeeAsset,
          reason: refusal.name,
        );
      }
      // SideSwap out of reach: the same.
      liquid.onPreparePayjoin = (_) => Left(_failure('network: down'));
      final offline = await wallet.estimateNetworkFeeSats(
        address: 'lq1qq',
        amountSats: 1,
      );
      expect(
        offline.getLeft().toNullable()?.code,
        PixHubErrorCode.insufficientFeeAsset,
      );
    });
  });

  test('any other build failure tries no PayJoin', () async {
    liquid.onPrepare = (_) => Left(_failure('asset balance is zero'));
    final built = await wallet.prepareFunding(address: 'lq1qq', amountSats: 1);
    expect(
      built.getLeft().toNullable()?.code,
      PixHubErrorCode.insufficientFunds,
    );
    expect(liquid.payjoinRequests, isEmpty);
  });

  test('a confirm the PayJoin checks refuse is not sent', () {
    final result = LiquidPixWithdrawalWallet.classifyDraftFailure(
      _refused(PayjoinRefusal.other),
    );
    expect(result, isA<PixFundingNotSent>());
    expect(
      (result as PixFundingNotSent).failure.code,
      PixHubErrorCode.fundingFailed,
    );
  });

  test(
    'signs exactly the reviewed draft, under the Liquid spend lock',
    () async {
      final result = await wallet.send(_draft);

      expect(result, isA<PixFundingSent>());
      expect((result as PixFundingSent).txid, 'txid-1');
      expect(result.networkFeeSats, 152);
      expect(liquid.signed, ['draft-1']);
      expect(liquid.holders, ['pix:withdrawalFunding']);
      // Nothing is built again at the confirm.
      expect(liquid.requests, isEmpty);
      expect(coordinator.isBusy, isFalse);
    },
  );

  test('uses the process-wide spend lock by default', () async {
    final shared = LiquidPixWithdrawalWallet(
      _FakeLiquid(LiquidSpendCoordinator.instance),
    );
    final gate = Completer<void>();
    final other = LiquidSpendCoordinator.instance.protect(
      'other',
      () => gate.future,
    );

    final funding = shared.send(_draft);
    await Future<void>.delayed(Duration.zero);
    expect(LiquidSpendCoordinator.instance.currentHolder, 'other');

    gate.complete();
    await other;
    expect(await funding, isA<PixFundingSent>());
  });

  test('waits while another Liquid spend holds the lock', () async {
    final gate = Completer<void>();
    final swap = coordinator.protect('sideswap:assetSwap', () => gate.future);
    await Future<void>.delayed(Duration.zero);

    final funding = wallet.send(_draft);
    await Future<void>.delayed(Duration.zero);
    expect(liquid.signed, isEmpty);

    gate.complete();
    await swap;
    expect(await funding, isA<PixFundingSent>());
    expect(liquid.signed, ['draft-1']);
  });

  test('a confirm that timed out on the lock signs nothing and says the '
      'wallet is busy', () async {
    final short = LiquidSpendCoordinator(
      acquireTimeout: const Duration(milliseconds: 20),
    );
    final busy = LiquidPixWithdrawalWallet(liquid, coordinator: short);
    final gate = Completer<void>();
    final peg = short.protect('sideswap:pegOutFunding', () => gate.future);
    await Future<void>.delayed(Duration.zero);

    final result = await busy.send(_draft);

    expect(result, isA<PixFundingNotSent>());
    expect(
      (result as PixFundingNotSent).failure.code,
      PixHubErrorCode.walletBusy,
    );
    gate.complete();
    await peg;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(liquid.signed, isEmpty);
  });

  test('reads the DePix balance only', () async {
    final balance = await wallet.depixBalanceSats();
    expect(balance.getRight().toNullable(), 12300000000);
  });

  group('a failed confirm', () {
    // The core refused the draft as reviewed, before signing anything.
    for (final kind in [
      ServiceFailureKind.draftStale,
      ServiceFailureKind.feeLimitExceeded,
      ServiceFailureKind.amountChanged,
    ]) {
      test('${kind.name}: not sent, the review changed', () async {
        liquid.sendResult = Left(_failure('refused', kind));

        final result = await wallet.send(_draft);

        expect(result, isA<PixFundingNotSent>());
        expect(
          (result as PixFundingNotSent).failure.code,
          PixHubErrorCode.reviewChanged,
        );
      });
    }

    test('an unknown broadcast is uncertain, whatever its text', () async {
      liquid.sendResult = Left(
        _failure('not connected', ServiceFailureKind.submissionUnknown),
      );

      expect(await wallet.send(_draft), isA<PixFundingUncertain>());
    });

    // Texts of mooze-core and of the Dart service, as `ServiceFailure.message`
    // carries them.
    final notSent = <String, PixHubErrorCode>{
      'insufficient L-BTC for fees: missing 120 sats':
          PixHubErrorCode.insufficientFeeAsset,
      'lwk buildAssetTx failed: InsufficientFunds { missing_sats: 10 }':
          PixHubErrorCode.insufficientFunds,
      'lwk signTx failed: invalid mnemonic': PixHubErrorCode.fundingFailed,
      'mnemonic not available': PixHubErrorCode.fundingFailed,
      'lwk confirmSend failed: no mnemonic in the secure store':
          PixHubErrorCode.fundingFailed,
      'not connected': PixHubErrorCode.walletUnavailable,
    };
    notSent.forEach((message, code) {
      test('stopped before the broadcast: $message', () async {
        liquid.sendResult = Left(_failure(message));

        final result = await wallet.send(_draft);

        expect(result, isA<PixFundingNotSent>());
        expect((result as PixFundingNotSent).failure.code, code);
      });
    });

    // A broadcast error, a timeout or an unknown text can hide a transaction
    // that reached the network.
    const uncertain = [
      'lwk broadcastSignedPset failed: connection reset',
      'lwk confirmSend timeout',
      'lwk confirmSend failed: network: electrum unreachable',
      'something new',
    ];
    for (final message in uncertain) {
      test('uncertain: $message', () async {
        liquid.sendResult = Left(_failure(message));

        final result = await wallet.send(_draft);

        expect(result, isA<PixFundingUncertain>());
      });
    }

    test('a throw is uncertain', () async {
      liquid.throwOnSend = true;

      final result = await wallet.send(_draft);

      expect(result, isA<PixFundingUncertain>());
      expect(coordinator.isBusy, isFalse);
    });
  });

  group('the fee estimate', () {
    test('returns the L-BTC fee of a DePix transfer', () async {
      final fee = await wallet.estimateNetworkFeeSats(
        address: 'lq1qqdeposit',
        amountSats: 4689000000,
      );

      expect(fee.getRight().toNullable(), 152);
      expect(liquid.requests.single.assetId, depixAssetId);
    });

    test('names a missing L-BTC balance', () async {
      liquid.estimateResult = Left(
        _failure('insufficient L-BTC for fees: missing 120 sats'),
      );

      final fee = await wallet.estimateNetworkFeeSats(
        address: 'lq1qq',
        amountSats: 1,
      );

      expect(
        fee.getLeft().toNullable()?.code,
        PixHubErrorCode.insufficientFeeAsset,
      );
    });
  });
}
