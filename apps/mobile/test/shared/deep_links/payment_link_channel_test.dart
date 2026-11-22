import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/shared/deep_links/payment_link_channel.dart';
import 'package:mooze_mobile/shared/deep_links/pending_payment_link.dart';

const _bip21 =
    'bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?amount=0.001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = PaymentLinkChannel.channel;

  /// What the native side sends when a link opens the running app.
  Future<void> platformSends(Object? raw) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall('onLink', raw)),
    (_) {},
  );

  tearDown(() {
    PendingPaymentLink.take();
    PaymentLinkChannel.uninstall();
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('handleRaw', () {
    test('captures payment links of every supported scheme', () {
      expect(PaymentLinkChannel.handleRaw(_bip21), isTrue);
      expect(PendingPaymentLink.take(), _bip21);
      expect(PaymentLinkChannel.handleRaw('liquidnetwork:lq1abc'), isTrue);
      expect(PendingPaymentLink.take(), 'liquidnetwork:lq1abc');
      expect(PaymentLinkChannel.handleRaw(' liquid:lq1abc '), isTrue);
      expect(PendingPaymentLink.take(), 'liquid:lq1abc');
    });

    test('drops links of any other scheme', () {
      for (final raw in [
        'https://evil.example/settings/delete-wallet/deleting',
        '/settings/delete-wallet/deleting',
        'mooze:/home',
        'javascript:alert(1)',
      ]) {
        expect(PaymentLinkChannel.handleRaw(raw), isFalse, reason: raw);
      }
      expect(PendingPaymentLink.value.value, isNull);
    });

    test('drops links longer than the cap', () {
      const head = 'bitcoin:bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh?label=';
      final atCap = head + 'a' * (PaymentLinkChannel.maxLength - head.length);
      expect(atCap.length, PaymentLinkChannel.maxLength);
      expect(PaymentLinkChannel.handleRaw(atCap), isTrue);
      PendingPaymentLink.take();
      expect(PaymentLinkChannel.handleRaw('${atCap}a'), isFalse);
      expect(PendingPaymentLink.value.value, isNull);
    });

    test('drops malformed links', () {
      // `Uri.tryParse` rejects these; a stray `%` it re-encodes instead,
      // and the payment parser refuses the address later.
      expect(PaymentLinkChannel.handleRaw('bitcoin://[::1'), isFalse);
      expect(PaymentLinkChannel.handleRaw('liquid://a:b:c/'), isFalse);
      expect(PendingPaymentLink.value.value, isNull);
    });

    test('drops empty and non-text payloads', () {
      for (final raw in <Object?>[
        '',
        '   ',
        null,
        42,
        <String>[_bip21],
      ]) {
        expect(PaymentLinkChannel.handleRaw(raw), isFalse, reason: '$raw');
      }
      expect(PendingPaymentLink.value.value, isNull);
    });
  });

  group('install', () {
    test('captures the link the app was launched with', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'getInitialLink' ? _bip21 : null;
      });
      await PaymentLinkChannel.install();
      expect(calls, ['getInitialLink']);
      expect(PendingPaymentLink.value.value, _bip21);
    });

    test(
      'captures payment links sent while the app runs, and only those',
      () async {
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        await PaymentLinkChannel.install();
        expect(PendingPaymentLink.value.value, isNull);

        await platformSends('https://evil.example/home');
        expect(PendingPaymentLink.value.value, isNull);
        await platformSends(_bip21);
        expect(PendingPaymentLink.value.value, _bip21);
      },
    );

    test('listens before it asks, so no link falls between the two', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        // The platform delivers a link while Dart is still asking.
        await platformSends('liquidnetwork:lq1abc');
        return null;
      });
      await PaymentLinkChannel.install();
      expect(PendingPaymentLink.value.value, 'liquidnetwork:lq1abc');
    });

    test('a platform without the channel leaves boot alone', () async {
      await PaymentLinkChannel.install();
      expect(PendingPaymentLink.value.value, isNull);
    });
  });
}
