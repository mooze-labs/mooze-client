import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The apps outside this one, seen through the platform channels: the links
/// opened and the texts copied. With [opens] false, no app opens a link;
/// with [opensEmail] false, the phone has a browser and no email app.
class FakeBrowser {
  FakeBrowser(
    WidgetTester tester, {
    this.opens = true,
    this.opensEmail = true,
  }) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_urlLauncher, (call) async {
      final link = Uri.parse((call.arguments as Map)['url'] as String);
      launches.add(link);
      if (!opens || (link.scheme == 'mailto' && !opensEmail)) {
        throw PlatformException(code: 'ACTIVITY_NOT_FOUND');
      }
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copies.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_urlLauncher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  }

  static const _urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');

  final bool opens;
  final bool opensEmail;
  final List<Uri> launches = [];
  final List<String> copies = [];
}
