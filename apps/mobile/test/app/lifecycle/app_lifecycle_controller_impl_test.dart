import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mooze_mobile/app/lifecycle/app_lifecycle_controller_impl.dart';
import 'package:mooze_mobile/app/lifecycle/app_state.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/sync/domain/sync_orchestrator.dart';
import 'package:mooze_mobile/features/wallet/domain/usecases/delete_wallet.dart';
import 'package:mooze_mobile/shared/clock/clock.dart';

import '../../infra/core/core_test_fixtures.dart';

class _MockBoot extends Mock implements BootOrchestrator {}

class _MockSync extends Mock implements SyncOrchestrator {}

class _MockDelete extends Mock implements DeleteWalletUseCase {}

void main() {
  late _MockDelete delete;
  late AppLifecycleControllerImpl controller;
  late List<AppState> states;

  setUp(() {
    delete = _MockDelete();
    controller = AppLifecycleControllerImpl(
      boot: _MockBoot(),
      sync: _MockSync(),
      deleteWallet: delete,
      logger: MemoryLogger(),
      clock: const SystemClock(),
    );
    states = [];
    final sub = controller.state.listen(states.add);
    addTearDown(sub.cancel);
  });

  test('a delete that left some data still removed the wallet: the app '
      'starts over, and the caller learns what is left', () async {
    final partial = DeleteWalletResult.partial(const ['core_data']);
    when(() => delete()).thenAnswer((_) async => Right(partial));

    final result = await controller.deleteWalletAndReimport();
    await Future<void>.delayed(Duration.zero);

    expect(result.getRight().toNullable(), same(partial));
    // The seed, then the start over.
    expect(
      [for (final s in states) s.phase],
      [AppPhase.uninitialized, AppPhase.uninitialized],
    );
  });

  test('a failed delete leaves the app as it was', () async {
    when(() => delete()).thenAnswer(
      (_) async => const Left(CredentialFailure('keychain refused')),
    );

    final result = await controller.deleteWalletAndReimport();
    await Future<void>.delayed(Duration.zero);

    expect(result.isLeft(), isTrue);
    // Only the seed: nothing starts over.
    expect(states, hasLength(1));
  });
}
