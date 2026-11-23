import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/settings/domain/entities/export_method.dart';
import 'package:mooze_mobile/features/settings/presentation/widgets/logs/export_logs_dialog.dart';
import '../../../../shared/test_app.dart';

void main() {
  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      wrapForTest(Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () {
                ExportLogsDialog.show(context);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  group('ExportLogsDialog', () {
    testWidgets('should display title', (tester) async {
      await openDialog(tester);

      expect(find.text('Exportar Logs'), findsOneWidget);
    });

    testWidgets('should display description text', (tester) async {
      await openDialog(tester);

      expect(
        find.text(
          'Os logs do aplicativo ajudam nossa equipe a resolver problemas. Como você gostaria de compartilhar?',
        ),
        findsOneWidget,
      );
    });

    testWidgets('should display email button', (tester) async {
      await openDialog(tester);

      expect(find.text('Enviar por E-mail'), findsOneWidget);
    });

    testWidgets('should display share button', (tester) async {
      await openDialog(tester);

      expect(find.text('Salvar/Compartilhar'), findsOneWidget);
    });

    testWidgets('should display download icon', (tester) async {
      await openDialog(tester);

      expect(find.byIcon(Icons.file_download_outlined), findsOneWidget);
    });

    testWidgets('should return email when email button is tapped',
        (tester) async {
      ExportLogsChoice? result;

      await tester.pumpWidget(
        wrapForTest(Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await ExportLogsDialog.show(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Enviar por E-mail'));
      await tester.pumpAndSettle();

      expect(result?.method, ExportMethod.email);
      expect(result?.includeAmounts, isFalse);
    });

    testWidgets('should return share when share button is tapped',
        (tester) async {
      ExportLogsChoice? result;

      await tester.pumpWidget(
        wrapForTest(Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await ExportLogsDialog.show(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Salvar/Compartilhar'));
      await tester.pumpAndSettle();

      expect(result?.method, ExportMethod.share);
      expect(result?.includeAmounts, isFalse);
    });

    testWidgets('amounts stay out unless the user turns them on',
        (tester) async {
      ExportLogsChoice? result;

      await tester.pumpWidget(
        wrapForTest(Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await ExportLogsDialog.show(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Incluir valores'), findsOneWidget);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );

      await tester.tap(find.text('Incluir valores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salvar/Compartilhar'));
      await tester.pumpAndSettle();

      expect(result?.method, ExportMethod.share);
      expect(result?.includeAmounts, isTrue);
    });
  });
}
