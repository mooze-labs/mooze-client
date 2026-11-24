import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pastes [text] from the clipboard into the text field of [field], as its
/// Paste action does: over the whole text when [selectAll], otherwise at a
/// caret after the last character.
///
/// `enterText` replaces the whole text in one edit; a formatter cannot tell
/// it from a paste. This goes through the field's own paste, so the edit it
/// makes is the one a user's paste makes.
Future<void> pasteInto(
  WidgetTester tester,
  Finder field,
  String text, {
  bool selectAll = true,
}) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async => call.method == 'Clipboard.getData' ? {'text': text} : null,
  );
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  final editable = find.descendant(
    of: field,
    matching: find.byType(EditableText),
    matchRoot: true,
  );
  await tester.showKeyboard(editable);
  final controller = tester.widget<EditableText>(editable).controller;
  final length = controller.text.length;
  controller.selection = selectAll
      ? TextSelection(baseOffset: 0, extentOffset: length)
      : TextSelection.collapsed(offset: length);
  await tester
      .state<EditableTextState>(editable)
      .pasteText(SelectionChangedCause.toolbar);
  await tester.pump();
}
