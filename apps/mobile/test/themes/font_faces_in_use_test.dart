import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/themes/app_text_styles.dart';
import 'package:mooze_mobile/themes/app_theme.dart';

/// The italic texts of the app, by file, with the Geist weight they draw.
///
/// A text that takes its weight from the theme says nothing of it where it
/// asks for italic, so each italic text is listed here by hand.
const _italicTexts = {
  // `labelSmall` (w500), shown in debug builds only.
  'lib/features/pix/receive_pix/presentation/widgets/account_limits_display_widget.dart':
      500,
};

const _fontDir = 'assets/fonts/geist-font';

final _weightToken = RegExp(r'FontWeight\.(w[1-9]00|bold|normal)\b');

int _weight(String token) => switch (token) {
  'bold' => 700,
  'normal' => 400,
  _ => int.parse(token.substring(1)),
};

/// The app's Dart files, by path from the package, without comment lines.
Map<String, String> _sources() => {
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      file.path.replaceAll(r'\', '/'): file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n'),
};

/// The weights the code names, wherever it names them. A weight given to
/// a monospace text counts too: the scan cannot tell the family.
Set<int> _codeWeights() => {
  for (final code in _sources().values)
    for (final match in _weightToken.allMatches(code)) _weight(match[1]!),
};

/// The weights the themes give the text styles that Material and Cupertino
/// widgets draw with, Flutter's own defaults included. A style with no
/// weight draws at 400.
Future<Set<int>> _themeWeights(WidgetTester tester) async {
  final weights = <int>{};
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    late ThemeData material;
    late CupertinoTextThemeData cupertino;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Builder(
          builder: (context) => MaterialApp(
            // A new app per mode: the same one would animate from the
            // previous theme, and the first frame would still show it.
            key: ValueKey(mode),
            theme: AppTheme.lightTheme(context),
            darkTheme: AppTheme.darkTheme(context),
            themeMode: mode,
            home: Builder(
              builder: (context) {
                material = Theme.of(context);
                cupertino = CupertinoTheme.of(context).textTheme;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    for (final text in [material.textTheme, material.primaryTextTheme]) {
      for (final style in [
        text.displayLarge,
        text.displayMedium,
        text.displaySmall,
        text.headlineLarge,
        text.headlineMedium,
        text.headlineSmall,
        text.titleLarge,
        text.titleMedium,
        text.titleSmall,
        text.bodyLarge,
        text.bodyMedium,
        text.bodySmall,
        text.labelLarge,
        text.labelMedium,
        text.labelSmall,
      ]) {
        weights.add((style?.fontWeight ?? FontWeight.normal).value);
      }
    }
    for (final style in [
      cupertino.textStyle,
      cupertino.actionTextStyle,
      cupertino.actionSmallTextStyle,
      cupertino.tabLabelTextStyle,
      cupertino.navTitleTextStyle,
      cupertino.navLargeTitleTextStyle,
      cupertino.navActionTextStyle,
      cupertino.pickerTextStyle,
      cupertino.dateTimePickerTextStyle,
    ]) {
      weights.add((style.fontWeight ?? FontWeight.normal).value);
    }
  }
  return weights;
}

/// The Geist faces the app bundles: the font manifest built from
/// `pubspec.yaml`.
Future<List<({String asset, int weight, bool italic})>> _bundled() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  final geist = manifest.cast<Map<String, dynamic>>().singleWhere(
    (family) => family['family'] == AppTextStyles.fontFamily,
  );
  return [
    for (final font in (geist['fonts'] as List).cast<Map<String, dynamic>>())
      (
        asset: font['asset'] as String,
        weight: font['weight'] as int? ?? 400,
        italic: font['style'] == 'italic',
      ),
  ];
}

/// The app bundles a Geist file for each face its text draws, and no other.
///
/// A face the code asks for without its file draws in the nearest bundled
/// weight, which Flutter may thicken into a fake bold or slant into a fake
/// italic: a different look. A bundled file that no text draws only adds to
/// the app's size.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every weight the code and the themes ask of Geist has its '
      'upright file bundled', (tester) async {
    // Asset loads are real I/O: outside the test's fake clock.
    final faces = (await tester.runAsync(_bundled))!;
    final upright = {
      for (final face in faces)
        if (!face.italic) face.weight,
    };
    final asked = {..._codeWeights(), ...await _themeWeights(tester)};

    expect(
      asked.difference(upright),
      isEmpty,
      reason:
          'Text asks for these weights, but pubspec.yaml bundles no '
          'upright Geist file of them. Add the file of each weight.',
    );
  });

  testWidgets('every bundled upright Geist file is drawn by some text', (
    tester,
  ) async {
    // Asset loads are real I/O: outside the test's fake clock.
    final faces = (await tester.runAsync(_bundled))!;
    final upright = {
      for (final face in faces)
        if (!face.italic) face.weight,
    };
    final asked = {..._codeWeights(), ...await _themeWeights(tester)};

    expect(
      upright.difference(asked),
      isEmpty,
      reason:
          'No text asks for these weights. Remove their upright files from '
          'pubspec.yaml and $_fontDir.',
    );
  });

  test('the italic texts are the listed ones, and the bundled italic files '
      'are their weights', () async {
    final italic = {
      for (final MapEntry(key: path, value: code) in _sources().entries)
        if (code.contains('FontStyle.italic')) path,
    };
    expect(
      italic,
      _italicTexts.keys.toSet(),
      reason:
          'An italic text was added or removed. List each one in '
          '_italicTexts with the weight it draws, and bundle the italic '
          'Geist file of that weight.',
    );

    final bundledItalic = {
      for (final face in await _bundled())
        if (face.italic) face.weight,
    };
    expect(
      bundledItalic,
      _italicTexts.values.toSet(),
      reason:
          'The bundled italic files must be exactly the weights of the '
          'italic texts.',
    );
  });

  test('the font folder holds only the bundled files', () async {
    final bundled = {for (final face in await _bundled()) face.asset};
    final onDisk = {
      for (final file in Directory(_fontDir).listSync(recursive: true))
        if (file is File && file.path.endsWith('.ttf'))
          file.path.replaceAll(r'\', '/'),
    };
    expect(onDisk, bundled);
  });
}
