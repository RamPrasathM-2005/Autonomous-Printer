import 'package:frontend/widgets/admin/admin_primitives.dart';
import 'package:frontend/widgets/admin/admin_controls.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/screens/admin/printers_screen.dart';
import 'package:frontend/screens/admin/settings_screen.dart';
import 'package:frontend/screens/admin/users_screen.dart';
import 'package:frontend/screens/admin/departments_screen.dart';
import 'package:frontend/screens/admin/department_detail_dialog.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'ui_review_capture.dart';

void main() {
  setUp(() async {
    await SessionStore.write('admin_access_token', 'ui-test-token');
  });
  tearDown(() async {
    await SessionStore.clear('admin_access_token');
  });
  setUpAll(() async {
    for (final family in ['Manrope', 'Inter', 'Roboto', 'Ahem', 'monospace']) {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/Manrope-Regular.ttf'));
      await loader.load();
    }
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await icons.load();
    }
  });

  for (final width in [320.0, 390.0, 1280.0]) {
    for (final screen in [
      'printers',
      'users',
      'settings',
      'departments',
      'department-detail',
    ]) {
      testWidgets('Populated $screen controls at $width', (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final boundary = GlobalKey();
        final mutations = <String>[];
        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.adminTheme,
                  home: switch (screen) {
                    'printers' => const PrintersScreen(),
                    'users' => const UsersScreen(),
                    'departments' => const DepartmentsScreen(),
                    'department-detail' => const Scaffold(
                      body: DepartmentDetailDialog(
                        departmentId: 1,
                        departmentName: 'Engineering',
                      ),
                    ),
                    _ => const SettingsScreen(),
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await capture(tester, boundary, '$screen-${width.toInt()}');
            if (screen == 'printers') {
              expect(find.text('Validation pending'), findsOneWidget);
              expect(
                find.text('Printer offline or asleep · Paper low'),
                findsOneWidget,
              );
            }
            if (screen == 'printers' || screen == 'users') {
              final menu = find.byType(PopupMenuButton<int>).first;
              await tester.ensureVisible(menu);
              await tester.tap(menu);
              await tester.pumpAndSettle();
              expect(
                find.text(
                  screen == 'printers' ? 'Delete Mapping' : 'Delete User',
                ),
                findsOneWidget,
              );
              await capture(
                tester,
                boundary,
                '$screen-actions-${width.toInt()}',
              );
              await tester.tap(
                find.text(
                  screen == 'printers'
                      ? 'Edit Configuration'
                      : 'Edit User Account',
                ),
              );
              await tester.pumpAndSettle();
              expect(find.byType(AdminDialog), findsOneWidget);
              expect(tester.takeException(), isNull);
              await tester.tap(find.text('Cancel').last);
              await tester.pumpAndSettle();
            }
            if (screen == 'users') {
              if (width < 600) {
                await tester.ensureVisible(find.text('Filters').first);
                await tester.tap(find.text('Filters').first);
                await tester.pumpAndSettle();
              }

              await tester.ensureVisible(find.byType(AdminSelect<int?>).first);
              await tester.tap(find.byType(AdminSelect<int?>).first);
              await tester.pumpAndSettle();
              await capture(tester, boundary, 'users-select-${width.toInt()}');
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
            }
            if (['printers', 'users', 'departments'].contains(screen)) {
              final button = find.text(
                screen == 'printers'
                    ? 'Register Printer'
                    : screen == 'departments'
                    ? 'New Department'
                    : 'Add User',
              );
              await tester.ensureVisible(button);
              await tester.tap(button);
              await tester.pumpAndSettle();
              expect(find.byType(AdminDialog), findsOneWidget);
              expect(tester.takeException(), isNull);
              await capture(tester, boundary, '$screen-form-${width.toInt()}');
              await tester.tap(find.text('Cancel').last);
              await tester.pumpAndSettle();
              expect(find.byType(AdminDialog), findsNothing);
            }
            if (screen == 'printers') {
              await tester.tap(find.text('Agents (1)'));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              await capture(tester, boundary, 'agents-${width.toInt()}');
              await tester.ensureVisible(
                find.byType(PopupMenuButton<int>).first,
              );
              await tester.tap(find.byType(PopupMenuButton<int>).first);
              await tester.pumpAndSettle();
              expect(find.text('Find Printers'), findsOneWidget);
              expect(find.text('Delete Agent'), findsOneWidget);
              await tester.tap(find.text('Edit Agent'));
              await tester.pumpAndSettle();
              expect(find.byType(AdminDialog), findsOneWidget);
              expect(tester.takeException(), isNull);
              await tester.tap(find.text('Cancel').last);
              await tester.pumpAndSettle();
            }
            if (screen == 'departments') {
              final menu = find.byType(PopupMenuButton<int>).first;
              await tester.ensureVisible(menu);
              await tester.tap(menu);
              await tester.pumpAndSettle();
              expect(find.text('View Printing Activities'), findsOneWidget);
              expect(find.text('View Details'), findsOneWidget);
              await tester.tap(find.text('Edit Department'));
              await tester.pumpAndSettle();
              expect(find.byType(AdminDialog), findsOneWidget);
              expect(tester.takeException(), isNull);
              await tester.tap(find.text('Cancel').last);
              await tester.pumpAndSettle();
            }
            if (screen == 'settings') {
              await tester.enterText(find.byType(TextField).first, '3.50');
              await tester.tap(find.text('Pricing'));
              await tester.pumpAndSettle();
              await tester.tap(find.text('Pricing'));
              await tester.pumpAndSettle();
              expect(find.text('3.50'), findsOneWidget);
            }
            expect(mutations, isEmpty);
            await tester.pumpWidget(const SizedBox());
          },
          () => MockClient((request) async {
            if (request.method != 'GET') mutations.add(request.method);
            final path = request.url.path.replaceFirst('/achuppori', '');
            final dynamic data = switch (path) {
              '/api/auth/admin/me' => {
                'email': 'admin.ui@nec.edu.in',
                'role': 'ADMIN',
                'full_name': 'UI Administrator',
              },
              '/api/departments/1' => {
                'id': 1,
                'name': 'Engineering',
                'code': 'ENG',
                'users': [],
                'printers': [],
                'recent_jobs': [],
                'users_count': 1,
                'printers_count': 1,
                'jobs_count': 2,
                'pages_count': 4,
              },
              '/api/admin/settings' => {
                'current_admin_email': 'administrator@nec.edu.in',
                'email_provider': 'smtp',
                'smtp_host': 'smtp.example.test',
                'smtp_user': 'helpdesk@nec.edu.in',
              },
              '/api/admin/database/status' => {
                'status': 'healthy',
                'latency_ms': 3,
                'database_url_masked':
                    'mysql+pymysql://app:***@127.0.0.1:3306/achuppori',
                'total_departments': 1,
                'total_users': 1,
                'total_printers': 1,
                'total_print_jobs': 2,
              },
              '/api/departments' => [
                {'id': 1, 'name': 'Engineering', 'code': 'ENG'},
              ],
              '/api/admin/printers' => [
                {
                  'id': 'printer-1',
                  'display_name': 'Lab Printer',
                  'cups_printer_name': 'HP_LaserJet_400_M401dn_F36EC0',
                  'location': 'Main Campus Library Floor 1',
                  'server_name': 'Central Library Station',
                  'department_name': 'Computer Science and Engineering',
                  'server_id': 'agent-1',
                  'department_id': 1,
                  'is_active': true,
                  'is_enabled': true,
                },
                {
                  'id': 'printer-2',
                  'display_name': 'Colour Printer',
                  'cups_printer_name': 'Canon_Colour',
                  'server_name': 'Central Library Station',
                  'server_id': 'agent-1',
                  'is_active': false,
                  'is_enabled': true,
                  'test_status': 'PENDING',
                  'printer_state': 'OFFLINE',
                  'status_reason_code': 'PRINTER_OFFLINE',
                  'status_reason':
                      'Printer offline, powered off or asleep. Check power and network.',
                  'printer_alerts': ['PAPER_LOW'],
                },
              ],
              '/api/admin/print-agents' => [
                {
                  'id': 'agent-1',
                  'name': 'Lab Agent',
                  'department_id': 1,
                  'status': 'OFFLINE',
                },
              ],
              '/api/admin/users' => {
                'users': List.generate(
                  9,
                  (index) => {
                    'id': index + 1,
                    'email': 'student_${index + 1}@nec.edu.in',
                    'full_name': index == 1
                        ? 'Sample Student With A Longer Name'
                        : 'Sample Student ${index + 1}',
                    'roll_number': '241040${48 + index}',
                    'role': 'USER',
                    'is_active': index < 7,
                    'department_id': 1,
                    'department_name': 'Computer Science and Engineering',
                    'total_orders': index % 3,
                    'total_pages': index * 4,
                    'total_spent': index * 8.0,
                  },
                ),
                'total': 9,
                'total_pages': 1,
              },
              _ => <String, dynamic>{},
            };
            return http.Response(
              jsonEncode(data),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
      });
    }
  }
}
