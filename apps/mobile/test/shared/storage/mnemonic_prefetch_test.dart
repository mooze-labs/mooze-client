import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/storage/mnemonic_prefetch.dart';

const _channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
const _phrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late int reads;
  late bool locked;

  setUp(() {
    reads = 0;
    locked = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method != 'read') return null;
          reads++;
          // Before the first unlock, the Keychain refuses the read.
          if (locked) {
            throw PlatformException(code: '-25308', message: 'interaction');
          }
          return _phrase;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    MnemonicPrefetch.reset();
  });

  test('a failed read is not kept: the next reader, a retry of the boot, '
      'reads the Keychain again', () async {
    await expectLater(MnemonicPrefetch.start(), throwsA(isA<Exception>()));

    // The device is unlocked.
    locked = false;

    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 2);
  });

  test('a read that worked is kept', () async {
    locked = false;
    expect(await MnemonicPrefetch.start(), _phrase);
    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 1);
  });

  test('once released, the phrase is not kept: every reader reaches the '
      'Keychain', () async {
    locked = false;
    expect(await MnemonicPrefetch.start(), _phrase);
    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 1, reason: 'the boot readers share one read');

    MnemonicPrefetch.release();

    expect(await MnemonicPrefetch.get(), _phrase);
    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 3);
  });

  test('once released, a failed read still leaves the next one to the '
      'Keychain', () async {
    MnemonicPrefetch.release();
    await expectLater(MnemonicPrefetch.get(), throwsA(isA<Exception>()));

    locked = false;

    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 2);
  });

  test('another wallet drops the cache but not the release', () async {
    locked = false;
    MnemonicPrefetch.release();
    MnemonicPrefetch.clear();

    expect(await MnemonicPrefetch.get(), _phrase);
    expect(await MnemonicPrefetch.get(), _phrase);
    expect(reads, 2);
  });
}
