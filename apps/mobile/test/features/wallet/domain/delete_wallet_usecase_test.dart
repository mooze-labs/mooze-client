import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/repositories/notified_tx_registry.dart';
import 'package:mooze_mobile/domain/repositories/secure_credential_store.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/domain/repositories/wallet_directory_guard.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/shared/logging/structured_logger.dart';

import '../../../infra/core/core_test_fixtures.dart';

class _MockBoot extends Mock implements BootOrchestrator {}

class _MockSync extends Mock implements SyncOrchestrator {}

class _MockCredentials extends Mock implements SecureCredentialStore {}

class _MockTransactions extends Mock implements TransactionStore {}

class _MockNotified extends Mock implements NotifiedTxRegistry {}

class _MockDirectories extends Mock implements WalletDirectoryGuard {}

/// The working directories and the hooks the app gives the use case.
const _dirs = ['lwk-db', 'bdk-db'];
const _hooks = ['core_data', 'pin', 'logs'];

/// Every step that can fail without failing the delete, in run order.
const _steps = [
  'session',
  'pix',
  'transactions',
  'notifications',
  'directory:lwk-db',
  'directory:bdk-db',
  ..._hooks,
];

/// A device whose cleanup steps fail when their name is in [failing],
/// and which records every step that ran.
class _Device {
  _Device({this.failing = const {}, this.credentialsFail = false}) {
    when(() => sync.stop()).thenAnswer((_) async => ran.add('sync_stop'));
    when(() => boot.shutdown()).thenAnswer((_) async => ran.add('boot_stop'));
    when(
      () => transactions.deleteAll(),
    ).thenAnswer((_) async => _either('transactions'));
    when(
      () => notified.clear(),
    ).thenAnswer((_) async => _either('notifications'));
    when(() => credentials.delete()).thenAnswer((_) async {
      ran.add('credentials');
      return credentialsFail
          ? const Left(CredentialFailure('keychain refused'))
          : const Right(unit);
    });
    when(() => directories.wipe(any())).thenAnswer(
      (call) async => _either('directory:${call.positionalArguments.single}'),
    );
  }

  final Set<String> failing;
  final bool credentialsFail;
  final ran = <String>[];
  final boot = _MockBoot();
  final sync = _MockSync();
  final credentials = _MockCredentials();
  final transactions = _MockTransactions();
  final notified = _MockNotified();
  final directories = _MockDirectories();
  final logger = MemoryLogger();

  Either<StorageFailure, Unit> _either(String step) {
    ran.add(step);
    return failing.contains(step)
        ? const Left(StorageFailure('disk refused'))
        : const Right(unit);
  }

  Future<void> Function() _step(String step) => () async {
    ran.add(step);
    if (failing.contains(step)) throw StateError('$step refused');
  };

  DeleteWalletUseCase useCase() => DeleteWalletUseCase(
    boot: boot,
    sync: sync,
    credentials: credentials,
    transactionStore: transactions,
    notifiedTxRegistry: notified,
    directoryGuard: directories,
    workingDirs: _dirs,
    logger: logger,
    sessionCleanup: _step('session'),
    pixCleanup: _step('pix'),
    postDeleteHooks: [
      for (final hook in _hooks) WalletCleanupStep(hook, _step(hook)),
    ],
  );
}

/// What every complete run does, in order.
const _allSteps = [
  'sync_stop',
  'boot_stop',
  'session',
  'pix',
  'transactions',
  'notifications',
  'credentials',
  'directory:lwk-db',
  'directory:bdk-db',
  ..._hooks,
];

DeleteWalletResult _result(Either<Failure, DeleteWalletResult> r) =>
    r.getOrElse((f) => fail('the delete failed: ${f.message}'));

void main() {
  test('a delete where every step works is complete', () async {
    final device = _Device();

    final result = _result(await device.useCase()());

    expect(result.isComplete, isTrue);
    expect(result.failedSteps, isEmpty);
    expect(device.ran, _allSteps);
    expect(device.logger.hasTag('wallet.delete.end'), isTrue);
  });

  test('a failure at any step makes the delete partial and names that step, '
      'and every other step still runs', () async {
    for (final step in _steps) {
      final device = _Device(failing: {step});

      final result = _result(await device.useCase()());

      expect(result.isComplete, isFalse, reason: step);
      expect(result.failedSteps, [step], reason: step);
      expect(device.ran, _allSteps, reason: step);
      final partial = device.logger.logs.singleWhere(
        (r) => r.tag == 'wallet.delete.partial',
      );
      expect(partial.level, LogLevel.warn);
      expect(partial.fields['failed_steps'], [step]);
    }
  });

  test('every failed step is reported, in run order', () async {
    final device = _Device(failing: {'logs', 'pix', 'directory:bdk-db'});

    final result = _result(await device.useCase()());

    expect(result.failedSteps, ['pix', 'directory:bdk-db', 'logs']);
  });

  test('a mnemonic that cannot be deleted fails the delete: the wallet is '
      'still there, and nothing after it runs', () async {
    final device = _Device(credentialsFail: true);

    final result = await device.useCase()();

    expect(
      result.getLeft().toNullable(),
      isA<CredentialFailure>().having(
        (f) => f.message,
        'message',
        'keychain refused',
      ),
    );
    expect(device.ran, [
      'sync_stop',
      'boot_stop',
      'session',
      'pix',
      'transactions',
      'notifications',
      'credentials',
    ]);
  });

  test('running the delete again after a partial one tries every step '
      'again', () async {
    final failing = {'core_data'};
    final device = _Device(failing: failing);
    final useCase = device.useCase();
    expect(_result(await useCase()).failedSteps, ['core_data']);

    failing.clear();
    device.ran.clear();

    expect(_result(await useCase()).isComplete, isTrue);
    expect(device.ran, _allSteps);
  });
}
