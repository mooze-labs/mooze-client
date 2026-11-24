import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart';
import 'package:mooze_mobile/domain/failures/failure.dart';
import 'package:mooze_mobile/domain/services/platform_initializer.dart';
import 'package:mooze_mobile/features/boot/domain/boot_orchestrator.dart';
import 'package:mooze_mobile/features/boot/domain/boot_state.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

import '../../features/sync/sync_harness.dart' show MemoryTransactionStore;
import '../../infra/core/core_test_fixtures.dart' show MemoryLogger;
import '../../support/fake_mooze_core.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';
const _otherPhrase =
    'legal winner thank year wave sausage '
    'worth useful legal winner thank yellow';

class _ReadyPlatform implements PlatformInitializer {
  @override
  Future<Either<PlatformFailure, Unit>> run() async => const Right(unit);
}

/// The boot as the app wires it: the real boot, credential store, phrase
/// prefetch, session and chain services, over a fake core and a fake
/// Keychain.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int reads;
  late bool locked;
  late String stored;
  late FakeMoozeCore core;
  late ProviderContainer providers;

  setUp(() {
    reads = 0;
    locked = false;
    stored = _phrase;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method != 'read') return null;
          if ((call.arguments as Map)['key'] != MnemonicPrefetch.key) {
            return null;
          }
          reads++;
          // Before the first unlock, the Keychain refuses the read.
          if (locked) {
            throw PlatformException(code: '-25308', message: 'interaction');
          }
          return stored;
        });
    core = FakeMoozeCore()
      ..scriptEmptyWallet()
      ..returns(
        #authEnsureSession,
        const AuthEnsureDto(kind: AuthEnsureKind.ready),
      );
    providers = ProviderContainer(
      overrides: [
        moozeCoreProvider.overrideWith((_) async => core),
        transactionStoreProvider.overrideWith(
          (_) async => MemoryTransactionStore(),
        ),
        platformInitializerProvider.overrideWithValue(_ReadyPlatform()),
        loggerProvider.overrideWithValue(MemoryLogger()),
      ],
    );
    addTearDown(providers.dispose);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    MnemonicPrefetch.reset();
  });

  Future<BootOrchestrator> boot() =>
      providers.read(bootOrchestratorProvider.future);

  /// Whether every connect of [member] got the stored phrase. Compared
  /// here, so a failure never prints it.
  bool connectedWithThePhrase(Symbol member) {
    final calls = core.callsTo(member);
    return calls.isNotEmpty &&
        calls.every((c) => c.arg<String>('mnemonic') == _phrase);
  }

  test('the boot connects with the stored phrase, then keeps nothing: the '
      'next reader reaches the Keychain', () async {
    // As main() does, before the boot.
    MnemonicPrefetch.start().ignore();

    final booted = await (await boot()).start();

    expect(booted.getOrElse((_) => BootState.idle).isReady, isTrue);
    expect(connectedWithThePhrase(#liquidConnect), isTrue);
    expect(connectedWithThePhrase(#bitcoinConnect), isTrue);
    expect(reads, 1, reason: 'the boot shares one Keychain read');

    stored = _otherPhrase;

    expect(await MnemonicPrefetch.get() == _otherPhrase, isTrue);
    expect(reads, 2);
  });

  test('a boot that could not read the phrase reads it again when it is '
      'retried', () async {
    locked = true;
    MnemonicPrefetch.start().ignore();
    final orchestrator = await boot();

    expect((await orchestrator.start()).isLeft(), isTrue);
    expect(orchestrator.currentState.phase, BootPhase.error);
    expect(core.count(#liquidConnect), 0);

    // The device is unlocked; the supervisor retries the boot.
    locked = false;

    expect((await orchestrator.start()).isRight(), isTrue);
    expect(orchestrator.currentState.isReady, isTrue);
    expect(connectedWithThePhrase(#liquidConnect), isTrue);
    expect(connectedWithThePhrase(#bitcoinConnect), isTrue);
  });

  test('a boot whose connects failed reads the phrase again when it is '
      'retried', () async {
    core
      ..fails(#liquidConnect, CoreErrorKind.storage, once: true)
      ..fails(#bitcoinConnect, CoreErrorKind.storage, once: true);
    MnemonicPrefetch.start().ignore();
    final orchestrator = await boot();

    expect((await orchestrator.start()).isLeft(), isTrue);
    expect(reads, 1);

    expect((await orchestrator.start()).isRight(), isTrue);
    expect(reads, 2, reason: 'the phrase was not kept between the boots');
    expect(core.count(#liquidConnect), 2);
    expect(connectedWithThePhrase(#liquidConnect), isTrue);
    expect(connectedWithThePhrase(#bitcoinConnect), isTrue);
  });
}
