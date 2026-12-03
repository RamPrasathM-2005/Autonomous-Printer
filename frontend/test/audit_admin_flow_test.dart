import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/admin/job_detail_dialog.dart';
import 'package:frontend/screens/admin/reports_screen.dart';
import 'package:frontend/screens/admin/settings_screen.dart';
import 'package:frontend/widgets/admin/admin_primitives.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() => SessionStore.write('admin_access_token', 'audit-test'));
  tearDown(() => SessionStore.clear('admin_access_token'));

  testWidgets('Pricing displays server rates and saves only the edited rate', (
    tester,
  ) async {
    final settings = <String, dynamic>{
      'per_page_rate': 3.25,
      'color_page_rate': 8.50,
      'base_fee': 0.50,
      'max_upload_mb': 20,
      'release_code_refresh_hours': 24,
      'max_otp_attempts': 5,
      'max_print_retries': 2,
      'heartbeat_timeout_seconds': 60,
    };
    final writes = <Map<String, dynamic>>[];
    Finder input(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (widget) =>
            widget is AdminInput && widget.decoration?.labelText == label,
      ),
      matching: find.byType(TextField),
    );
    await http.runWithClient(
      () async {
        await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
        await tester.pumpAndSettle();
        final colour = input('Colour (₹/page)');
        expect(tester.widget<TextField>(colour).controller!.text, '8.5');
        expect(
          tester
              .widget<TextField>(input('Black-and-white (₹/page)'))
              .controller!
              .text,
          '3.25',
        );
        await tester.enterText(colour, '1');
        final save = find.text('Save changes');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(writes, [
          {'color_page_rate': 1.0},
        ]);
        expect(find.text('Settings saved.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        if (!request.url.path.endsWith('/admin/settings')) {
          return http.Response('{}', 200);
        }
        if (request.method == 'PATCH') {
          final patch = jsonDecode(request.body) as Map<String, dynamic>;
          writes.add(patch);
          settings.addAll(patch);
        }
        return http.Response(jsonEncode(settings), 200);
      }),
    );
  });

  testWidgets('User reports send the user filter and accept short job IDs', (
    tester,
  ) async {
    final requests = <Uri>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          const MaterialApp(home: ReportsScreen(initialUserId: 42)),
        );
        await tester.pumpAndSettle();
        expect(
          requests
              .where((u) => u.path.endsWith('/reports/jobs'))
              .single
              .queryParameters['user_id'],
          '42',
        );
        expect(
          requests.where((u) => u.path.endsWith('/reports/department')),
          isEmpty,
        );
        expect(find.text('User #42 jobs (1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        requests.add(request.url);
        final path = request.url.path;
        final Object data = path.endsWith('/reports/jobs')
            ? {
                'jobs': [
                  {'id': 'x', 'status': 'COMPLETED', 'pages': 1},
                ],
                'total': 1,
                'total_pages': 1,
              }
            : path.endsWith('/reports/analytics')
            ? <String, dynamic>{}
            : <dynamic>[];
        return http.Response(jsonEncode(data), 200);
      }),
    );
  });

  testWidgets('Dashboard partial job data is replaced by fetched details', (
    tester,
  ) async {
    var detailRequests = 0;
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: JobDetailDialog(
                jobId: 'x',
                initialData: {'id': 'x', 'document_name': 'Partial.pdf'},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(detailRequests, 1);
        expect(find.text('Detailed.pdf'), findsWidgets);
        expect(find.text('Partial.pdf'), findsNothing);
        expect(find.text('PAPER_JAM'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      () => MockClient((request) async {
        expect(request.url.path, endsWith('/reports/jobs/x'));
        detailRequests++;
        return http.Response(
          jsonEncode({
            'id': 'x',
            'order_id': 'order',
            'document_name': 'Detailed.pdf',
            'status': 'FAILED',
            'amount': 33,
            'total_sheets': 6,
            'is_duplex': true,
            'retry_count': 2,
            'cups_printer_name': 'queue',
            'user_roll_number': 'roll',
            'error_code': 'PAPER_JAM',
            'mime_type': 'application/pdf',
          }),
          200,
        );
      }),
    );
  });
}
