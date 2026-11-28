import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/admin/job_detail_dialog.dart';
import 'package:frontend/screens/admin/reports_screen.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() => SessionStore.write('admin_access_token', 'audit-test'));
  tearDown(() => SessionStore.clear('admin_access_token'));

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
