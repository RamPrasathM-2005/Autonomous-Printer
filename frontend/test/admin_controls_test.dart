import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/screens/admin/printers_screen.dart';
import 'package:frontend/screens/admin/settings_screen.dart';
import 'package:frontend/screens/admin/users_screen.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'ui_review_capture.dart';

void main() {
  setUpAll(() async {
    for (final family in ['Inter', 'Roboto', 'Ahem']) {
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

  for (final width in [390.0, 1280.0]) {
    for (final screen in ['printers', 'users', 'settings']) {
      testWidgets('Populated $screen controls at $width', (tester) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        SessionStore.write('admin_access_token', 'ui-test-token');
        addTearDown(() => SessionStore.clear('admin_access_token'));
        final boundary = GlobalKey();
        final mutations = <String>[];
        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.lightTheme,
                  home: switch (screen) {
                    'printers' => const PrintersScreen(),
                    'users' => const UsersScreen(),
                    _ => const SettingsScreen(),
                  },
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await capture(tester, boundary, '$screen-${width.toInt()}');
            if (screen != 'settings') {
              final button = find.text(
                screen == 'printers' ? 'Register Printer' : 'Add User',
              );
              await tester.ensureVisible(button);
              await tester.tap(button);
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsOneWidget);
              expect(tester.takeException(), isNull);
              await capture(tester, boundary, '$screen-form-${width.toInt()}');
              await tester.tap(find.text('Cancel').last);
              await tester.pumpAndSettle();
              expect(find.byType(AlertDialog), findsNothing);
            }
            expect(mutations, isEmpty);
            await tester.pumpWidget(const SizedBox());
          },
          () => MockClient((request) async {
            if (request.method != 'GET') mutations.add(request.method);
            final path = request.url.path.replaceFirst('/achuppori', '');
            final dynamic data = switch (path) {
              '/api/departments' => [
                {'id': 1, 'name': 'Engineering', 'code': 'ENG'},
              ],
              '/api/admin/printers' => [
                {
                  'id': 'printer-1',
                  'display_name': 'Lab Printer',
                  'cups_printer_name': 'lab',
                  'server_id': 'agent-1',
                  'department_id': 1,
                  'is_active': true,
                  'is_enabled': true,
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
                'users': [
                  {
                    'id': 1,
                    'email': 'sample@nec.edu.in',
                    'full_name': 'Sample Student',
                    'role': 'STUDENT',
                    'is_active': true,
                    'department_id': 1,
                    'department_name': 'Engineering',
                  },
                ],
                'total': 1,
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
