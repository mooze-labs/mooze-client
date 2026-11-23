import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app never reads the location. `safe_device` declares the Android
/// location permissions for a check the app turns off, so the app manifest
/// removes them from the merged one. The release check runs
/// `aapt dump permissions` on the built APK; this test guards the source.
void main() {
  final manifest = File(
    'android/app/src/main/AndroidManifest.xml',
  ).readAsStringSync();

  /// Each `<uses-permission ...>` element of [xml], by permission name.
  Map<String, String> usesPermissions(String xml) => {
    for (final match in RegExp(r'<uses-permission\b[^>]*>').allMatches(xml))
      RegExp(r'android:name="([^"]+)"').firstMatch(match.group(0)!)!.group(1)!:
          match.group(0)!,
  };

  test('the manifest declares the tools namespace for the merge rules', () {
    expect(
      manifest,
      contains('xmlns:tools="http://schemas.android.com/tools"'),
    );
  });

  for (final permission in const [
    'android.permission.ACCESS_FINE_LOCATION',
    'android.permission.ACCESS_COARSE_LOCATION',
  ]) {
    test('$permission is removed from the merged manifest', () {
      final element = usesPermissions(manifest)[permission];

      expect(element, isNotNull);
      expect(element, contains('tools:node="remove"'));
    });
  }

  test('no manifest of the app asks for a location permission', () {
    for (final variant in const ['main', 'debug', 'profile']) {
      final file = File('android/app/src/$variant/AndroidManifest.xml');
      if (!file.existsSync()) continue;
      final permissions = usesPermissions(file.readAsStringSync());
      for (final MapEntry(key: name, value: element) in permissions.entries) {
        if (!name.contains('LOCATION')) continue;
        expect(
          element,
          contains('tools:node="remove"'),
          reason: '$variant asks for $name',
        );
      }
    }
  });

  test('iOS has no location usage text, so it never asks either', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();

    expect(plist, isNot(contains('NSLocation')));
  });
}
