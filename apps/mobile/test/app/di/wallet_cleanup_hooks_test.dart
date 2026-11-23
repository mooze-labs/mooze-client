import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mooze_mobile/app/di/wallet_cleanup_hooks.dart';
import 'package:mooze_mobile/features/setup/presentation/providers/onboarding_provider.dart';
import 'package:mooze_mobile/services/app_logger_service.dart';
import 'package:mooze_mobile/services/log_config.dart';

import '../../shared/database_test_helpers.dart';
import '../../support/temp_log_storage.dart';

void main() {
  test(
    'after a wallet delete, the next launch shows the onboarding again',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final onboarding = container.read(onboardingServiceProvider);
      await onboarding.setOnboardingCompleted();

      final resetOnboarding = container.read(
        Provider((ref) => buildOnboardingResetHook(ref)),
      );
      await resetOnboarding();

      expect(await onboarding.isOnboardingCompleted(), isFalse);
    },
  );

  test('removing the wallet deletes its logs and support exports', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final device = TempLogDevice();
    addTearDown(device.dispose);
    final db = buildInMemoryDatabase();
    addTearDown(db.close);
    final logger = AppLoggerService()..storageForTesting = device.storage();
    await logger.initialize(db, config: LogConfig.production);
    logger.warning('Send', 'a line about the wallet');
    await logger.flushForTesting();
    File('${device.exportsDir.path}/mooze_logs_x.zip')
      ..createSync(recursive: true)
      ..writeAsStringSync('zip');
    expect(device.logFile.existsSync(), isTrue);

    for (final hook in buildLegacyCleanupHooks()) {
      try {
        await hook();
      } catch (_) {
        // Other hooks clear the secure storage, which has no platform
        // here. Each hook is independent.
      }
    }

    expect(device.filesIn(device.root), isEmpty);
    expect(await db.getAllLogs(), isEmpty);
  });
}
