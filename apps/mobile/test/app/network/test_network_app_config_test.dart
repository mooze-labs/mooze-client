import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/app/network/test_network_guard.dart';

/// The build settings of one configuration of an Xcode target, by name.
Map<String, Map<String, String>> _xcodeConfigurations(
  String project,
  String listId,
) {
  final list = RegExp(
    '$listId /\\* [^*]+ \\*/ = \\{\\s*isa = XCConfigurationList;\\s*'
    r'buildConfigurations = \(([^)]*)\)',
  ).firstMatch(project);
  if (list == null) throw StateError('no configuration list $listId');
  final ids = RegExp(r'(\w{24}) /\*').allMatches(list.group(1)!);
  return {
    for (final id in ids.map((m) => m.group(1)!))
      ..._xcodeConfiguration(project, id),
  };
}

Map<String, Map<String, String>> _xcodeConfiguration(
  String project,
  String id,
) {
  final block = RegExp(
    '\\t\\t$id /\\* [^*]+ \\*/ = \\{\\n(.*?)\\n\\t\\t\\};',
    dotAll: true,
  ).firstMatch(project)!.group(1)!;
  final name = RegExp(
    r'^\t\t\tname = "?([^";]+)"?;$',
    multiLine: true,
  ).firstMatch(block)!.group(1)!;
  final settings = {
    for (final m in RegExp(
      r'^\t\t\t\t([A-Z_\[\]=*a-z"]+) = "?([^";]*)"?;$',
      multiLine: true,
    ).allMatches(block))
      m.group(1)!: m.group(2)!,
  };
  final base = RegExp(
    r'baseConfigurationReference = \w+ /\* ([^*]+) \*/;',
  ).firstMatch(block);
  if (base != null) settings['baseConfigurationReference'] = base.group(1)!;
  return {name: settings};
}

void main() {
  const prodAndroidId = 'com.mooze.mooze';
  const prodIosId = 'com.moozelabs.mooze';

  group('Android', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    test('the production app keeps its id and name', () {
      expect(gradle, contains('applicationId = "$prodAndroidId"'));
      expect(gradle, contains('"Mooze"'));
      expect(manifest, contains(r'android:label="${appLabel}"'));
    });

    test('MOOZE_NETWORK=testnet or regtest makes the test app: the id '
        'suffix the app checks at start, and its own name', () {
      expect(gradle, contains('project.findProperty("dart-defines")'));
      expect(gradle, contains('Base64.getDecoder()'));
      expect(
        gradle,
        contains(
          'val testNetworkApp = dartDefines["MOOZE_NETWORK"] in '
          'setOf("testnet", "regtest")',
        ),
      );
      expect(
        gradle,
        contains(
          'if (testNetworkApp) {\n'
          '            applicationIdSuffix = "$testNetworkAppIdSuffix"\n'
          '        }',
        ),
      );
      expect(
        gradle,
        contains(
          'manifestPlaceholders["appLabel"] = '
          'if (testNetworkApp) "Mooze Dev" else "Mooze"',
        ),
      );
    });

    test('no product flavor: the release commands of CI and README need no '
        '--flavor', () {
      expect(gradle, isNot(contains('productFlavors')));
    });
  });

  group('iOS', () {
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final runner = _xcodeConfigurations(project, '97C147051CF9000F007C117D');
    final tests = _xcodeConfigurations(project, '331C8087294A63A400263BE5');
    final projectLevel = _xcodeConfigurations(
      project,
      '97C146E91CF9000F007C117D',
    );

    test('every target has the three dev configurations', () {
      const names = {
        'Debug',
        'Release',
        'Profile',
        'Debug-dev',
        'Release-dev',
        'Profile-dev',
      };
      expect(runner.keys.toSet(), names);
      expect(tests.keys.toSet(), names);
      expect(projectLevel.keys.toSet(), names);
    });

    test('the production configurations keep the production app', () {
      for (final name in ['Debug', 'Release', 'Profile']) {
        final s = runner[name]!;
        expect(s['PRODUCT_BUNDLE_IDENTIFIER'], prodIosId, reason: name);
        expect(s['APP_DISPLAY_NAME'], 'Mooze', reason: name);
        expect(
          s['CODE_SIGN_ENTITLEMENTS'],
          'Runner/Runner.entitlements',
          reason: name,
        );
      }
    });

    test('the dev configurations make the test app: its id suffix, name '
        'and Keychain group', () {
      for (final base in ['Debug', 'Release', 'Profile']) {
        final name = '$base-dev';
        final s = runner[name]!;
        expect(
          s['PRODUCT_BUNDLE_IDENTIFIER'],
          '$prodIosId$testNetworkAppIdSuffix',
          reason: name,
        );
        expect(s['APP_DISPLAY_NAME'], 'Mooze Dev', reason: name);
        expect(
          s['CODE_SIGN_ENTITLEMENTS'],
          'Runner/RunnerDev.entitlements',
          reason: name,
        );
        expect(s['baseConfigurationReference'], '$name.xcconfig');
        // The rest is the production configuration.
        final prod = Map.of(runner[base]!)
          ..remove('baseConfigurationReference');
        final dev = Map.of(s)..remove('baseConfigurationReference');
        for (final key in [
          'PRODUCT_BUNDLE_IDENTIFIER',
          'APP_DISPLAY_NAME',
          'CODE_SIGN_ENTITLEMENTS',
        ]) {
          prod.remove(key);
          dev.remove(key);
        }
        expect(dev, prod, reason: name);
        expect(
          tests[name]!['baseConfigurationReference'],
          'Pods-RunnerTests.${name.toLowerCase()}.xcconfig',
        );
      }
    });

    test('the name on the home screen comes from the configuration', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      expect(
        plist,
        contains(
          '<key>CFBundleDisplayName</key>\n\t<string>\$(APP_DISPLAY_NAME)'
          '</string>',
        ),
      );
    });

    test('the test app keeps its secure items in its own Keychain group, '
        'never in the one of the production app', () {
      final dev = File('ios/Runner/RunnerDev.entitlements').readAsStringSync();
      final prod = File('ios/Runner/Runner.entitlements').readAsStringSync();

      expect(
        dev,
        contains(
          '<key>keychain-access-groups</key>\n\t<array>\n'
          '\t\t<string>\$(AppIdentifierPrefix)$prodIosId'
          '$testNetworkAppIdSuffix</string>\n\t</array>',
        ),
      );
      // The production app keeps its default group: its own app id.
      expect(prod, isNot(contains('keychain-access-groups')));
    });

    test('the dev scheme builds the dev configurations; Runner the '
        'production ones', () {
      final dev = File(
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/dev.xcscheme',
      ).readAsStringSync();
      final prod = File(
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme',
      ).readAsStringSync();
      final configurations = RegExp(r'buildConfiguration = "([^"]+)"');

      expect(configurations.allMatches(dev).map((m) => m.group(1)).toSet(), {
        'Debug-dev',
        'Profile-dev',
        'Release-dev',
      });
      expect(
        configurations.allMatches(prod).map((m) => m.group(1)).toSet(),
        isNot(contains(endsWith('-dev'))),
      );
    });

    test('CocoaPods and Flutter know the dev configurations', () {
      final podfile = File('ios/Podfile').readAsStringSync();
      expect(podfile, contains("'Debug-dev' => :debug"));
      expect(podfile, contains("'Profile-dev' => :release"));
      expect(podfile, contains("'Release-dev' => :release"));
      for (final name in ['Debug-dev', 'Release-dev', 'Profile-dev']) {
        final xcconfig = File('ios/Flutter/$name.xcconfig').readAsStringSync();
        expect(
          xcconfig,
          contains(
            '#include? "Pods/Target Support Files/Pods-Runner/'
            'Pods-Runner.${name.toLowerCase()}.xcconfig"',
          ),
        );
        expect(xcconfig, contains('#include "Generated.xcconfig"'));
      }
    });
  });

  test('the env files of the test networks name the network the Android '
      'build reads', () {
    for (final name in ['testnet', 'regtest']) {
      expect(
        File('config/env/$name.json').readAsStringSync(),
        contains('"MOOZE_NETWORK": "$name"'),
      );
    }
  });
}
