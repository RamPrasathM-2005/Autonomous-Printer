import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/widgets/admin/admin_controls.dart';
import 'package:frontend/widgets/admin/stat_card.dart';
import 'package:frontend/widgets/admin/admin_spinner.dart';

void main() {
  testWidgets(
    'Admin spoke loader stops when hidden or reduced motion is enabled',
    (tester) async {
      final semantics = tester.ensureSemantics();
      Future<void> render({required bool reduced, required bool visible}) =>
          tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.adminTheme,
              home: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: TickerMode(
                  enabled: visible,
                  child: const Scaffold(
                    body: Center(child: AdminSpinner(label: 'Loading reports')),
                  ),
                ),
              ),
            ),
          );
      await render(reduced: false, visible: true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.hasScheduledFrame, isTrue);
      expect(find.bySemanticsLabel('Loading reports'), findsOneWidget);
      await render(reduced: true, visible: true);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await render(reduced: false, visible: false);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'Select keeps nullable choices, keyboard dismissal and validation',
    (tester) async {
      final form = GlobalKey<FormState>();
      int? selected = 1;
      final changes = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.adminTheme,
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: StatefulBuilder(
                builder: (context, setState) => Form(
                  key: form,
                  child: AdminSelect<int?>(
                    label: 'Department',
                    value: selected,
                    items: const [
                      DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All departments'),
                      ),
                      DropdownMenuItem<int?>(
                        value: 1,
                        child: Text('Engineering'),
                      ),
                      DropdownMenuItem<int?>(value: 2, child: Text('Science')),
                    ],
                    validator: (value) =>
                        value == null ? 'Select a department' : null,
                    onChanged: (value) {
                      changes.add(value);
                      setState(() => selected = value);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_rounded), findsWidgets);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      await tester.tap(find.byType(DropdownButton<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Science').last);
      await tester.pumpAndSettle();
      expect(changes, [2]);
      expect(form.currentState!.validate(), isTrue);
      await tester.tap(find.byType(DropdownButton<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All departments').last);
      await tester.pumpAndSettle();
      expect(changes, [2, null]);
      expect(form.currentState!.validate(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('Select a department'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Collapsed settings retain unsaved input', (tester) async {
    final controller = TextEditingController(text: '2.00');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.adminTheme,
        home: Scaffold(
          body: AdminSection(
            title: 'Pricing',
            children: [
              TextField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'Page rate'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '3.50');
    await tester.tap(find.text('Pricing'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(controller.text, '3.50');
    await tester.tap(find.text('Pricing'));
    await tester.pumpAndSettle();
    expect(find.text('3.50'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Seven counts use a compact neutral summary at phone width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.adminTheme,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: AdminMetrics(
              children: List.generate(
                7,
                (i) => StatCard(
                  title: 'Count $i',
                  value: '$i',
                  icon: Icons.business,
                  iconColor: AppTheme.primary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(AdminMetrics)).height, lessThan(440));
    expect(find.byType(Card), findsNothing);
    expect(find.byIcon(Icons.business), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
