import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/features/pix/hub/data/datasources/pix_withdrawal_record_store.dart';
import 'package:mooze_mobile/features/pix/hub/data/repositories/liquid_pix_withdrawal_wallet.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_hub_failure.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_key.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal.dart';
import 'package:mooze_mobile/features/pix/hub/domain/entities/pix_withdrawal_record.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/controllers/pix_send_controller.dart';
import 'package:mooze_mobile/shared/entities/asset.dart' show depixAssetId;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../infra/core/core_test_fixtures.dart' show balanceDto;
import '../../../../shared/fake_core_sync_helpers.dart';
import '../../../../support/fake_wallet.dart';
import '../../../../support/pix_send_fakes.dart';
import '../check_digit_core_sync_helpers.dart';

const _cpf = '52998224725';
const _deposit = 4689 * PixWithdrawal.depixUnitsPerCent;

/// The Pix withdrawal over the real Liquid service and a fake core: the
/// review builds the deposit as a draft of the core, and the confirm signs
/// that draft by its id, never a new build.
void main() {
  useCoreSyncHelpers(const CheckDigitCoreSyncHelpers());

  late FakeWallet wallet;
  late PixWithdrawalRecordStore store;
  late PixSendController controller;

  /// The drafts the core signed, by id.
  List<String> confirmed() => [
    for (final c in wallet.core.callsTo(#liquidConfirmSend))
      c.arg<String>('draftId'),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = PixWithdrawalRecordStore(await SharedPreferences.getInstance());
    wallet = await FakeWallet.connect();
    final core = wallet.core;
    core.returns(
      #liquidReceiveAddress,
      const ReceiveAddressDto(chain: ChainDto.liquid, address: 'lq1qqrefund'),
    );
    core.returns(
      #liquidBalance,
      balanceDto(ChainDto.liquid, {
        null: 100000,
        depixAssetId: 10000 * 100 * PixWithdrawal.depixUnitsPerCent,
      }),
    );
    core.returns(
      #liquidEstimateFee,
      FeeEstimateDto(
        chain: ChainDto.liquid,
        priority: FeePriorityDto.medium,
        absoluteFeeSat: BigInt.from(150),
      ),
    );
    var built = 0;
    core.answer<SendDraftDto>(#liquidPrepareSend, (call) {
      final request = call.arg<SendRequestDto>('request');
      built++;
      return draftDto(
        id: 'pix-draft-$built',
        destination: request.destination,
        amountSat: request.amountSat.toInt(),
        feeSat: 200 + built,
        chain: ChainDto.liquid,
        assetId: request.assetId,
      );
    });
    core.returns(
      #liquidConfirmSend,
      broadcastDto(
        txid: 'pix-tx',
        destination: 'lq1qqdepositw-1',
        amountSat: _deposit,
        feeSat: 201,
        chain: ChainDto.liquid,
      ),
    );
    controller = PixSendController(
      repository: FakeWithdrawalRepository(),
      wallet: LiquidPixWithdrawalWallet(wallet.liquid),
      records: store,
      now: () => testStart,
      schedule: (_, _) => FakeTimer(),
    );
    controller.startFromKey(PixKeyType.cpf, _cpf);
    controller.setAmount(4590);
  });

  tearDown(() {
    if (controller.mounted) controller.dispose();
  });

  test(
    'the confirm signs exactly the draft whose fee the review showed',
    () async {
      expect(await controller.requestQuote(), isTrue);

      final request = wallet.core
          .callsTo(#liquidPrepareSend)
          .single
          .arg<SendRequestDto>('request');
      expect(request.destination, 'lq1qqdepositw-1');
      expect(request.amountSat, BigInt.from(_deposit));
      expect(request.assetId, depixAssetId);
      expect(controller.state.quote!.networkFeeSats, 201);

      expect(await controller.confirmAndFund(), isTrue);

      expect(confirmed(), ['pix-draft-1']);
      expect(store.load().single.fundingTxid, 'pix-tx');
      // No send that builds again at the confirm.
      expect(wallet.core.count(#liquidSendBounded), 0);
      expect(wallet.core.count(#liquidSendExact), 0);
      expect(wallet.core.callsTo(#liquidPrepareSend), hasLength(1));
    },
  );

  test('a draft the core no longer signs as reviewed sends nothing, and the '
      'review shows a new draft and its fee', () async {
    wallet.core.fails(#liquidConfirmSend, CoreErrorKind.draftStale, once: true);
    expect(await controller.requestQuote(), isTrue);

    expect(await controller.confirmAndFund(), isFalse);

    final state = controller.state;
    expect(state.phase, PixSendPhase.readyForReview);
    expect(state.failure?.code, PixHubErrorCode.reviewChanged);
    expect(state.quote!.funding!.id, 'pix-draft-2');
    expect(state.quote!.networkFeeSats, 202);
    expect(store.load().single.fundingStatus, PixFundingStatus.notSent);

    expect(await controller.confirmAndFund(), isTrue);
    expect(confirmed(), ['pix-draft-1', 'pix-draft-2']);
  });

  test('an unknown broadcast is never confirmed again', () async {
    wallet.core.fails(
      #liquidConfirmSend,
      CoreErrorKind.submissionUnknown,
      once: true,
    );
    expect(await controller.requestQuote(), isTrue);

    expect(await controller.confirmAndFund(), isTrue);

    expect(controller.state.phase, PixSendPhase.outcomeUnknown);
    expect(store.load().single.fundingStatus, PixFundingStatus.uncertain);
    expect(await controller.confirmAndFund(), isFalse);
    expect(confirmed(), ['pix-draft-1']);
  });
}
