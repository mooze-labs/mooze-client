import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/setup/presentation/screens/import_wallet/providers/seed_phrase_provider.dart';

/// A valid BIP39 phrase: its checksum passes.
const _validPhrase =
    'abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon about';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> platformCalls;

  setUp(() {
    platformCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Iterable<MethodCall> clipboardWrites() =>
      platformCalls.where((c) => c.method == 'Clipboard.setData');

  test('a pasted phrase is cleared from the clipboard after import', () async {
    final notifier = SeedPhraseNotifier();

    expect(notifier.importFullPhrase(_validPhrase, pasted: true), isTrue);
    await notifier.clearClipboardIfPasted();

    final writes = clipboardWrites().toList();
    expect(writes, hasLength(1));
    expect((writes.single.arguments as Map)['text'], '');
  });

  test('a phrase that was not pasted leaves the clipboard alone', () async {
    final notifier = SeedPhraseNotifier();

    expect(notifier.importFullPhrase(_validPhrase), isTrue);
    await notifier.clearClipboardIfPasted();

    expect(platformCalls, isEmpty);
  });

  test('the clipboard is never read to decide', () async {
    final notifier = SeedPhraseNotifier();

    notifier.importFullPhrase(_validPhrase, pasted: true);
    await notifier.clearClipboardIfPasted();

    // A read would show the iOS "Allow Paste" banner.
    expect(platformCalls.where((c) => c.method == 'Clipboard.getData'), isEmpty);
  });

  test('the paste is remembered until the phrase is reset', () async {
    final notifier = SeedPhraseNotifier();

    notifier.importFullPhrase(_validPhrase, pasted: true);
    notifier.importFullPhrase(_validPhrase);
    expect(notifier.state.pastedFromClipboard, isTrue);

    notifier.reset();
    expect(notifier.state.pastedFromClipboard, isFalse);
  });

  test('clears only once', () async {
    final notifier = SeedPhraseNotifier();

    notifier.importFullPhrase(_validPhrase, pasted: true);
    await notifier.clearClipboardIfPasted();
    await notifier.clearClipboardIfPasted();

    expect(clipboardWrites(), hasLength(1));
  });
}
