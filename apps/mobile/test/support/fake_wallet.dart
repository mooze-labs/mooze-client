import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' as v2;
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/domain/entities/wallet_credentials.dart';
import 'package:mooze_mobile/domain/events/sync_outcome.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/secure_credential_store.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_strategy.dart';
import 'package:mooze_mobile/features/wallet/data/repositories/service_backed_wallet_repository.dart';
import 'package:mooze_mobile/features/wallet/di/providers/wallet_repository_provider.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/refresh_wallet.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/balance_provider.dart';
import 'package:mooze_mobile/infra/core/core_bitcoin_wallet_service.dart';
import 'package:mooze_mobile/infra/core/core_liquid_wallet_service.dart';
import 'package:mooze_mobile/shared/concurrency/liquid_spend_coordinator.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../infra/core/core_test_fixtures.dart' show MemoryLogger, txDto;
import 'fake_clock.dart';
import 'fake_mooze_core.dart';

/// The wallet of the money-flow tests.
///
/// The real Core services, the real repository and the real controller run
/// over a [FakeMoozeCore], so a test scripts the bridge (a broadcast that
/// times out, a send that never answers) and sees what the screens make
/// of it. Only the native library is fake.
class FakeWallet {
  FakeWallet._({
    required this.core,
    required this.clock,
    required this.logger,
    required this.bitcoin,
    required this.liquid,
    required this.repository,
    required this.sync,
  });

  /// Builds the wallet and connects both chains. [core] keeps the scripts
  /// the test set before; the members of an empty wallet that it has not
  /// scripted answer as an empty wallet.
  static Future<FakeWallet> connect({
    FakeMoozeCore? core,
    FakeClock? clock,
  }) async {
    final fake = core ?? FakeMoozeCore();
    fake.scriptEmptyWallet();
    final time = clock ?? FakeClock();
    final logger = MemoryLogger();
    final bitcoin = CoreBitcoinWalletService(
      core: fake,
      logger: logger,
      clock: time,
    );
    const credentials = WalletCredentials(
      mnemonic: testMnemonic,
      network: AppNetwork.mainnet,
    );
    final liquid = CoreLiquidWalletService(
      core: fake,
      logger: logger,
      clock: time,
    );
    for (final service in [bitcoin, liquid]) {
      final connected = await service.connect(credentials);
      if (connected.isLeft()) {
        throw StateError('FakeWallet: ${service.chain} did not connect');
      }
    }
    return FakeWallet._(
      core: fake,
      clock: time,
      logger: logger,
      bitcoin: bitcoin,
      liquid: liquid,
      repository: ServiceBackedWalletRepository(
        liquid: liquid,
        bitcoin: bitcoin,
        spendCoordinator: LiquidSpendCoordinator(),
      ),
      sync: RecordingSync(),
    );
  }

  /// The mnemonic of the BIP39 test vectors. The fake core never reads it.
  static const testMnemonic =
      'abandon abandon abandon abandon abandon abandon '
      'abandon abandon abandon abandon abandon about';

  final FakeMoozeCore core;
  final FakeClock clock;
  final MemoryLogger logger;
  final CoreBitcoinWalletService bitcoin;
  final CoreLiquidWalletService liquid;
  final ServiceBackedWalletRepository repository;

  /// The refreshes the screens asked for.
  final RecordingSync sync;

  /// The balances the screens show. The screens read them from the balance
  /// snapshot and the sync, not from the core, so the test sets them here.
  final Map<Asset, BigInt> balances = {};

  /// The providers the send, swap and peg screens read, all on this
  /// wallet.
  List<Override> get overrides => [
    v2.moozeCoreProvider.overrideWith((ref) async => core),
    v2.clockProvider.overrideWithValue(clock),
    v2.loggerProvider.overrideWithValue(logger),
    v2.bitcoinWalletServiceProvider.overrideWithValue(bitcoin),
    v2.liquidWalletServiceProvider.overrideWithValue(liquid),
    v2.refreshWalletProvider.overrideWith(
      (ref) async => RefreshWalletUseCase(sync),
    ),
    walletRepositoryProvider.overrideWith((ref) async => Right(repository)),
    allBalancesProvider.overrideWith((ref) async => Map.of(balances)),
  ];

  Future<void> dispose() async {
    await bitcoin.dispose();
    await liquid.dispose();
  }
}

/// A [SyncOrchestrator] that records the refreshes and does nothing else.
class RecordingSync implements SyncOrchestrator {
  /// The strategies of the refreshes, in order.
  final refreshes = <SyncStrategy>[];

  @override
  Future<Either<SyncFailure, SyncOutcome>> refresh({
    SyncStrategy strategy = SyncStrategy.light,
  }) async {
    refreshes.add(strategy);
    return Right(SyncOutcome.empty(ChainId.liquid));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnsupportedError(
    'RecordingSync: ${symbolName(invocation.memberName)} is not faked',
  );
}

/// Secure storage of the wallet credentials, in memory.
class MemoryCredentialStore implements SecureCredentialStore {
  MemoryCredentialStore([this.credentials]);

  WalletCredentials? credentials;

  @override
  Future<Either<CredentialFailure, WalletCredentials>> load() async {
    final stored = credentials;
    return stored == null
        ? const Left(CredentialFailure('no credentials'))
        : Right(stored);
  }

  @override
  Future<Either<CredentialFailure, Unit>> save(WalletCredentials value) async {
    credentials = value;
    return const Right(unit);
  }

  @override
  Future<Either<CredentialFailure, Unit>> delete() async {
    credentials = null;
    return const Right(unit);
  }

  @override
  Future<Either<CredentialFailure, bool>> exists() async =>
      Right(credentials != null);
}

/// The [SendDraftDto] the core keeps for a review of [amountSat] to
/// [destination]: confirming [id] signs that draft.
SendDraftDto draftDto({
  required String id,
  required String destination,
  required int amountSat,
  int feeSat = 150,
  ChainDto chain = ChainDto.bitcoin,
  String? assetId,
  bool drain = false,
  String? feeAssetId,
  int? assetFeeSat,
}) => SendDraftDto(
  draftId: id,
  chain: chain,
  destination: destination,
  assetId: assetId ?? (chain == ChainDto.liquid ? Asset.lbtc.id : null),
  amountSat: BigInt.from(amountSat),
  feeSat: BigInt.from(feeSat),
  drain: drain,
  inputs: const [
    '4a5e1e4baab89f3a32518a88c31bc87f618f76673e2cc77ab2127b7afdeda33b:0',
  ],
  expiresAtMs: BigInt.from(4102444800000),
  feeAssetId: feeAssetId,
  assetFeeSat: assetFeeSat == null ? null : BigInt.from(assetFeeSat),
);

/// The [BroadcastResultDto] of a send of [amountSat] to [destination].
BroadcastResultDto broadcastDto({
  required String txid,
  required String destination,
  required int amountSat,
  int feeSat = 150,
  ChainDto chain = ChainDto.bitcoin,
}) => BroadcastResultDto(
  chain: chain,
  txId: txid,
  transaction: txDto(
    id: txid,
    chain: chain,
    direction: DirectionDto.outgoing,
    source: chain == ChainDto.bitcoin ? SourceDto.bdk : SourceDto.lwk,
    amountSat: amountSat,
    feeSat: feeSat,
    address: destination,
  ),
  feePaidSat: BigInt.from(feeSat),
);
