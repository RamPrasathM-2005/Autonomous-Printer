import 'package:frontend/widgets/admin/admin_date_range.dart';
import 'package:frontend/widgets/admin/admin_controls.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/screens/admin/reports_screen.dart';
import 'package:frontend/screens/admin/admin_dashboard_screen.dart';
import 'package:frontend/services/session_store.dart';
import 'package:frontend/config/theme.dart';

import 'ui_review_capture.dart';

void main() {
  setUp(() async {
    await SessionStore.write('admin_access_token', 'audit-token');
  });
  tearDown(() async {
    await SessionStore.clear('admin_access_token');
  });
  setUpAll(() async {
    // Use real fallback glyph widths rather than Flutter's square Ahem test font.
    for (final family in ['Manrope', 'Inter', 'Roboto', 'Ahem', 'monospace']) {
      final loader = FontLoader(family);
      loader.addFont(
        File('assets/fonts/Manrope-Regular.ttf')
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
      await loader.load();
    }
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      final icons = FontLoader('MaterialIcons');
      icons.addFont(
        File(
          '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
      await icons.load();
    }
  });
  for (final width in [1440.0, 800.0, 390.0]) {
    for (final dashboard in [true, false]) {
      testWidgets(
        'Populated ${dashboard ? "dashboard" : "reports"} at $width',
        (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final requests = <Uri>[];
          final job = <String, dynamic>{
            'id': 'audit-job',
            'order_id': 'audit-order',
            'document_name': 'Audit.pdf',
            'user_name': 'Audit Student',
            'department_name': 'Engineering',
            'department_id': 1,
            'printer_name': 'Lab Printer',
            'pages': 4,
            'copies': 1,
            'is_color': false,
            'status': 'COMPLETED',
            'created_at': '2026-10-23 09:00:00',
            'completed_at': '2026-10-23 09:01:00',
          };
          final summary = <String, dynamic>{
            'department_name': 'All Departments',
            'total_jobs': 1,
            'total_pages': 4,
            'successful_jobs': 1,
            'failed_jobs': 0,
            'cancelled_jobs': 0,
            'color_pages': 0,
            'bw_pages': 4,
            'color_jobs': 0,
            'bw_jobs': 1,
            'avg_pages_per_job': 4.0,
            'total_amount': 8.0,
          };
          final boundary = GlobalKey();
          await http.runWithClient(
            () async {
              await tester.pumpWidget(
                RepaintBoundary(
                  key: boundary,
                  child: MaterialApp(
                    debugShowCheckedModeBanner: false,
                    theme: AppTheme.adminTheme,
                    home: dashboard
                        ? const AdminDashboardScreen()
                        : const ReportsScreen(),
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(
                requests.any(
                  (u) =>
                      u.path ==
                      (dashboard
                          ? '/achuppori/api/admin/dashboard'
                          : '/achuppori/api/reports/department'),
                ),
                isTrue,
              );
              expect(
                find.textContaining('Admin authentication token missing'),
                findsNothing,
              );
              expect(tester.takeException(), isNull);
              await capture(
                tester,
                boundary,
                '${dashboard ? "dashboard" : "reports"}-${width.toInt()}',
              );
              if (dashboard) {
                expect(find.text('Audit.pdf'), findsOneWidget);
                final search = find.byType(TextField).last;
                await tester.ensureVisible(search);
                await tester.enterText(search, 'not-a-document');
                await tester.pumpAndSettle();
                expect(find.text('Audit.pdf'), findsNothing);
                await tester.enterText(search, 'Audit.pdf');
                await tester.pumpAndSettle();
                expect(find.text('Audit.pdf'), findsNWidgets(2));
              } else {
                expect(find.text('Reported Print Jobs'), findsWidgets);
                final department = find.byType(AdminSelect<int?>).first;
                await tester.ensureVisible(department);
                await tester.tap(department);
                await tester.pumpAndSettle();
                await tester.tap(find.text('Dept: Engineering (ENG)').last);
                await tester.pumpAndSettle();
                expect(
                  requests.any(
                    (u) =>
                        u.path == '/achuppori/api/reports/department' &&
                        u.queryParameters['department_id'] == '1',
                  ),
                  isTrue,
                );
                expect(
                  requests.any(
                    (u) =>
                        u.path == '/achuppori/api/reports/jobs' &&
                        u.queryParameters['department_id'] == '1',
                  ),
                  isTrue,
                );
                if (width == 1440.0) {
                  await tester.ensureVisible(find.text('Custom Range'));
                  await tester.tap(find.text('Custom Range'));
                  await tester.pumpAndSettle();
                  expect(find.byType(AdminDateRangePicker), findsOneWidget);
                  await capture(tester, boundary, 'report-calendar-1440');
                  await tester.tap(find.text('Cancel'));
                  await tester.pumpAndSettle();
                  expect(find.byType(AdminDateRangePicker), findsNothing);
                  await tester.ensureVisible(find.text('Email reports'));
                  await tester.tap(find.text('Email reports'));
                  await tester.pumpAndSettle();
                  await tester.tap(find.text('Send'));
                  await tester.pumpAndSettle();
                  expect(
                    find.text('0 reports sent. Some deliveries failed.'),
                    findsOneWidget,
                  );
                  expect(find.textContaining('Not configured'), findsWidgets);
                  expect(tester.takeException(), isNull);
                  await tester.tap(find.text('Close'));
                  await tester.pumpAndSettle();
                  await tester.ensureVisible(find.text('Jobs (1)'));
                  await tester.tap(find.text('Jobs (1)'));
                  await tester.pumpAndSettle();
                  expect(find.text('Audit.pdf'), findsOneWidget);
                  await capture(tester, boundary, 'report-jobs-1440');
                }
              }
            },
            () => MockClient((request) async {
              requests.add(request.url);
              dynamic data;
              switch (request.url.path.replaceFirst('/achuppori', '')) {
                case '/api/auth/admin/me':
                  data = {
                    'email': 'admin.ui@nec.edu.in',
                    'role': 'ADMIN',
                    'full_name': 'UI Administrator',
                  };
                case '/api/reports/scheduled/trigger':
                  data = {
                    'success': false,
                    'dispatched_count': 0,
                    'recipients': [
                      {'role': 'PRINCIPAL', 'email': '', 'status': 'FAILED'},
                    ],
                  };
                case '/api/admin/dashboard':
                  data = {
                    ...summary,
                    'total_departments': 1,
                    'total_users': 1,
                    'total_printers': 1,
                    'total_print_jobs': 1,
                    'total_pages_printed': 4,
                    'successful_print_jobs': 1,
                    'failed_print_jobs': 0,
                    'recent_activity': [job],
                    'department_summary': [],
                  };
                case '/api/departments':
                  data = [
                    {'id': 1, 'name': 'Engineering', 'code': 'ENG'},
                  ];
                case '/api/admin/printers':
                  data = [
                    {'id': 'audit-printer', 'display_name': 'Lab Printer'},
                  ];
                case '/api/reports/analytics':
                  data = {
                    'summary': summary,
                    'volume_trend': [
                      {
                        'label': 'Oct 2026',
                        'pages': 4,
                        'jobs': 1,
                        'revenue': 8.0,
                      },
                    ],
                    'daily_activity': [
                      {'date': '2026-10-23', 'pages': 4, 'jobs': 1},
                    ],
                    'department_performance': [
                      {
                        'department_id': 1,
                        'department_name': 'Engineering',
                        'jobs': 1,
                        'pages': 4,
                        'revenue': 8.0,
                        'color_pages': 0,
                        'bw_pages': 4,
                      },
                    ],
                    'printer_stats': [
                      {
                        'printer_id': 'audit-printer',
                        'printer_name': 'Lab Printer',
                        'jobs': 1,
                        'pages': 4,
                        'revenue': 8.0,
                        'utilization_percent': 100.0,
                        'success_rate': 100.0,
                      },
                    ],
                    'user_demographics': {
                      'student_users': 1,
                      'faculty_users': 0,
                      'total_active_users': 1,
                      'avg_pages_per_user': 4.0,
                      'active_users_list': [],
                    },
                    'remarks': {'observations': [], 'recommendations': []},
                  };
                case '/api/reports/department':
                  data = {
                    'summary': summary,
                    'user_stats': [],
                    'printer_stats': [],
                  };
                case '/api/reports/jobs':
                  data = {
                    'jobs': [job],
                    'total': 1,
                    'total_pages': 1,
                    'page': 1,
                    'page_size': 10,
                  };
                default:
                  return http.Response('{}', 404);
              }
              return http.Response(
                jsonEncode(data),
                200,
                headers: {'content-type': 'application/json'},
              );
            }),
          );
        },
      );
    }
  }
}
