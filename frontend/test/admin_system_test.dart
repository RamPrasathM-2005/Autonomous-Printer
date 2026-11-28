import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/screens/admin/admin_shell.dart';
import 'package:frontend/screens/admin/job_detail_dialog.dart';
import 'package:frontend/services/session_store.dart';
import 'package:frontend/widgets/admin/admin_chart.dart';
import 'package:frontend/widgets/admin/admin_controls.dart';
import 'package:frontend/widgets/admin/admin_date_range.dart';
import 'package:frontend/widgets/admin/admin_primitives.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'ui_review_capture.dart';

void main() {
  setUp(() async {
    await SessionStore.write('admin_access_token', 'ui-profile-test');
  });
  tearDown(() async {
    await SessionStore.clear('admin_access_token');
  });
  setUpAll(() async {
    for (final family in ['Manrope', 'Roboto', 'Ahem']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/Manrope-Regular.ttf'))).load();
    }
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      await (FontLoader('MaterialIcons')..addFont(
            File(
              '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
          ))
          .load();
    }
  });

  testWidgets(
    'Sidebar shows authenticated email and preserves edits when collapsed',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final text = TextEditingController();
      addTearDown(text.dispose);
      final requests = <http.Request>[];
      final boundary = GlobalKey();
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                theme: AppTheme.adminTheme,
                debugShowCheckedModeBanner: false,
                home: AdminShell(
                  currentSection: AdminNavSection.dashboard,
                  title: 'Dashboard',
                  body: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AdminInput(
                      controller: text,
                      decoration: const InputDecoration(labelText: 'Note'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('signed-in.admin@nec.edu.in'), findsOneWidget);
          await tester.enterText(find.byType(TextField), 'Unsaved note');
          await tester.tap(find.byTooltip('Collapse sidebar'));
          await tester.pumpAndSettle();
          expect(find.text('Departments'), findsNothing);
          expect(find.byTooltip('Departments'), findsOneWidget);
          expect(find.text('Unsaved note'), findsOneWidget);
          await capture(tester, boundary, 'sidebar-collapsed-1280');
          await tester.tap(find.byTooltip('Expand sidebar'));
          await tester.pumpAndSettle();
          expect(find.text('Departments'), findsOneWidget);
          expect(text.text, 'Unsaved note');
          expect(requests.every((request) => request.method == 'GET'), isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode({
              'email': 'signed-in.admin@nec.edu.in',
              'role': 'ADMIN',
            }),
            200,
          );
        }),
      );
    },
  );

  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'Job details retain order data and cancelling retry sends no request at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final requests = <http.Request>[];
        final boundary = GlobalKey();
        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  theme: AppTheme.adminTheme,
                  debugShowCheckedModeBanner: false,
                  home: const Scaffold(
                    body: JobDetailDialog(
                      jobId: 'ui-job',
                      initialData: {
                        'id': 'ui-job',
                        'order_id': 'ui-order',
                        'document_name': 'Semester notes.pdf',
                        'status': 'FAILED',
                        'pages': 12,
                        'copies': 2,
                        'total_sheets': 24,
                        'retry_count': 0,
                        'amount': 48.0,
                        'is_duplex': false,
                        'cups_printer_name': 'library',
                        'user_roll_number': 'student-1',
                        'mime_type': 'application/pdf',
                        'user_name': 'Sample Student',
                        'department_name': 'Computer Science and Engineering',
                        'printer_name': 'Library Printer',
                        'error_code': 'QUEUE_UNAVAILABLE',
                        'error_message': 'Printer queue unavailable.',
                      },
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('ui-order'), findsOneWidget);
            expect(tester.takeException(), isNull);
            await capture(tester, boundary, 'job-detail-${width.toInt()}');
            await tester.tap(find.text('Retry Print Job'));
            await tester.pumpAndSettle();
            expect(find.text('Confirm Retry'), findsOneWidget);
            await tester.tap(find.text('Cancel'));
            await tester.pumpAndSettle();
            expect(find.text('Confirm Retry'), findsNothing);
            expect(find.text('Semester notes.pdf'), findsWidgets);
            expect(requests, isEmpty);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          },
          () => MockClient((request) async {
            requests.add(request);
            return http.Response('{}', 500);
          }),
        );
      },
    );

    testWidgets(
      'Calendar applies an ordered range and cancel preserves it at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        DateTimeRange? result;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              theme: AppTheme.adminTheme,
              debugShowCheckedModeBanner: false,
              home: Scaffold(
                body: Builder(
                  builder: (context) => FilledButton(
                    onPressed: () async {
                      final picked = await showDialog<DateTimeRange>(
                        context: context,
                        builder: (_) => AdminDateRangePicker(
                          firstDate: DateTime(2026),
                          lastDate: DateTime(2026, 12, 31),
                          initialRange:
                              result ??
                              DateTimeRange(
                                start: DateTime(2026, 11, 10),
                                end: DateTime(2026, 11, 12),
                              ),
                        ),
                      );
                      if (picked != null) result = picked;
                    },
                    child: const Text('Choose dates'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Choose dates'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('20').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('25').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await capture(tester, boundary, 'date-range-${width.toInt()}');
        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();
        expect(result?.start, DateTime(2026, 11, 20));
        expect(result?.end, DateTime(2026, 11, 25));
        await tester.tap(find.text('Choose dates'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(result?.start, DateTime(2026, 11, 20));
        expect(result?.end, DateTime(2026, 11, 25));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Long forms scroll while actions remain reachable at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bool? confirmed;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.adminTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AdminDialog(
                      title: const Text('Edit account'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < 12; i++)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: AdminInput(
                                decoration: InputDecoration(
                                  labelText: 'Field $i',
                                ),
                              ),
                            ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  );
                },
                child: const Text('Edit'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Field 11'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Last field');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(confirmed, isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Programmatic select reset updates the trigger without a change callback',
    (tester) async {
      int? value = 1;
      final changes = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.adminTheme,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SizedBox(
                width: 240,
                child: Column(
                  children: [
                    AdminSelect<int?>(
                      label: 'Department',
                      value: value,
                      items: const [
                        DropdownMenuItem(
                          value: null,
                          child: Text('All departments'),
                        ),
                        DropdownMenuItem(value: 1, child: Text('Engineering')),
                      ],
                      onChanged: (next) {
                        changes.add(next);
                        update(() => value = next);
                      },
                    ),
                    TextButton(
                      onPressed: () => update(() => value = null),
                      child: const Text('Reset'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('All departments'), findsOneWidget);
      expect(changes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Populated charts expose exact values on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          theme: AppTheme.adminTheme,
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AdminBarChart(
                title: 'Monthly print volume',
                unit: 'pages',
                points: [
                  AdminChartPoint('Oct', 0),
                  AdminChartPoint('Nov', 48),
                  AdminChartPoint('Dec', 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Nov: 48 pages'));
    await tester.pumpAndSettle();
    expect(find.text('Nov: 48 pages'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, boundary, 'chart-320');
  });
}
