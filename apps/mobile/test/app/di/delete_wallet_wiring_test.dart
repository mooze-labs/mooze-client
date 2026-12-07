import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/repositories/notified_tx_registry.dart';
import 'package:mooze_mobile/domain/repositories/transaction_store.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';

class _MockBoot extends Mock implements BootOrchestrator {}

class _MockSync extends Mock implements SyncOrchestrator {}

class _MockTransactions extends Mock implements TransactionStore {}

class _MockNotified extends Mock implements NotifiedTxRegistry {}

void main() {
  test('the wallet delete runs every cleanup step, the logs last', () async {
    final container = ProviderContainer(
      overrides: [
        bootOrchestratorProvider.overrideWith((_) async => _MockBoot()),
        syncOrchestratorProvider.overrideWith((_) async => _MockSync()),
        transactionStoreProvider.overrideWith((_) async => _MockTransactions()),
        notifiedTxRegistryProvider.overrideWith((_) async => _MockNotified()),
      ],
    );
    addTearDown(container.dispose);

    final delete = await container.read(deleteWalletUseCaseProvider.future);

    expect(delete.sessionCleanup, isNotNull);
    expect(delete.pixCleanup, isNotNull);
    final names = [for (final step in delete.postDeleteHooks) step.name];
    expect(names.toSet(), hasLength(names.length));
    expect(names, [
      'core_data',
      'app_database',
      'pending_swaps',
      'cross_chain',
      'biometric_unlock',
      'guided_tours',
      'auth_reset',
      'onboarding',
      'pin',
      'pending_transactions',
      'wallet_id',
      'balance_snapshots',
      'user_level',
      'support_id',
      'user_data',
      'previous_install',
      'logs',
    ]);
  });
}
