import 'package:cash_radar/shared/adaptive_dialog.dart';
import 'package:cash_radar/app/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('floating label is visible when the sheet opens and expands', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdaptiveAction<void>(
                context: context,
                builder: (_) => AdaptiveFormDialog(
                  title: const Text('Редактировать операцию'),
                  width: 460,
                  body: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: 'expense',
                        decoration: const InputDecoration(
                          labelText: 'Тип операции',
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: 'expense',
                            child: Text('Расход'),
                          ),
                        ],
                        onChanged: (_) {},
                      ),
                      const SizedBox(height: 600),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () {},
                      child: const Text('Сохранить'),
                    ),
                  ],
                ),
              ),
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    void expectLabelVisible() {
      final scroll = find
          .descendant(
            of: find.byType(AdaptiveFormDialog),
            matching: find.byType(SingleChildScrollView),
          )
          .first;
      final label = tester.getRect(find.text('Тип операции'));
      final viewport = tester.getRect(scroll);
      expect(label.top, greaterThanOrEqualTo(viewport.top));
      expect(label.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.takeException(), isNull);
    }

    expectLabelVisible();
    final top = tester.getTopLeft(
      find.byKey(const ValueKey('action-sheet-content')),
    );
    await tester.dragFrom(Offset(195, top.dy - 16), const Offset(0, -300));
    await tester.pumpAndSettle();
    expectLabelVisible();
  });
  testWidgets('opens a full-width sheet and returns the selected result', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showAdaptiveAction<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Форма'),
                    content: const TextField(),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Сохранить'),
                      ),
                    ],
                  ),
                );
              },
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(BottomSheet)).width, 390);
    expect(tester.getSize(find.byType(AlertDialog)).width, 390);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('keeps a dialog on a wide screen', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdaptiveAction<void>(
                context: context,
                builder: (_) => const AlertDialog(title: Text('Форма')),
              ),
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });
}
