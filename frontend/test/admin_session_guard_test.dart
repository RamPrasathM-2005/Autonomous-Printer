import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/admin/admin_session_guard.dart';
import 'package:frontend/services/admin_api_service.dart';
import 'package:frontend/services/admin_auth_service.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String marker(int seconds, {int? access}) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final timing = base64Url.encode(
    utf8.encode(
      jsonEncode({
        'admin_session_exp': now + seconds,
        'exp': now + (access ?? seconds),
      }),
    ),
  );
  return 'browser-admin.$timing.cookie';
}

Widget app() => MaterialApp(
  routes: {'/admin/login': (_) => const Scaffold(body: Text('Sign in'))},
  home: const AdminSessionGuard(child: Scaffold(body: Text('Protected'))),
);

void main() {
  setUp(() async {
    await SessionStore.write('admin_access_token', marker(300));
    await SessionStore.write('admin_refresh_token', 'browser-admin-refresh');
  });
  test(
    'expired credentials rejected during a write sign out without replay',
    () async {
      var calls = 0;
      await http.runWithClient(
        () async {
          await expectLater(AdminApiService.createPrinter({}), throwsException);
        },
        () => MockClient((request) async {
          calls++;
          final body = jsonDecode(request.body);
          expect(body['supports_color'], isFalse);
          expect(body['supports_duplex'], isFalse);
          return http.Response('{"error":"SESSION_EXPIRED"}', 401);
        }),
      );
      expect(calls, 1);
      expect(AdminAuthService.isAuthenticated, isFalse);
    },
  );

  test('rejected refresh returns directly to sign in', () async {
    await SessionStore.write('admin_access_token', marker(300, access: -1));
    await http.runWithClient(() async {
      expect(await AdminAuthService.getValidAccessToken(), isNull);
    }, () => MockClient((request) async => http.Response('{}', 401)));
    expect(AdminAuthService.isAuthenticated, isFalse);
  });

  test('ordinary permission denials preserve the session', () async {
    AdminAuthService.checkSession(http.Response('{"error":"FORBIDDEN"}', 403));
    expect(AdminAuthService.isAuthenticated, isTrue);
    AdminAuthService.checkSession(
      http.Response('{"error":"ADMIN_SIGN_IN_REQUIRED"}', 403),
    );
    expect(AdminAuthService.isAuthenticated, isFalse);
  });

  test(
    'transient GET failure retries once with the same report period',
    () async {
      var calls = 0;
      await http.runWithClient(
        () async {
          await AdminApiService.getAnalyticsReport(period: 'this_month');
        },
        () => MockClient((request) async {
          expect(request.url.queryParameters['period'], 'this_month');
          if (++calls == 1) throw http.ClientException('connection lost');
          return http.Response('{}', 200);
        }),
      );
      expect(calls, 2);
    },
  );
  testWidgets(
    'absolute timeout removes an open edit dialog and all admin routes',
    (tester) async {
      await tester.pumpWidget(app());
      showDialog<void>(
        context: tester.element(find.text('Protected')),
        builder: (_) => const AlertDialog(title: Text('Edit printer')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Edit printer'), findsOneWidget);
      await tester.pump(const Duration(seconds: 301));
      await tester.pumpAndSettle();
      expect(find.text('Sign in'), findsOneWidget);

      expect(find.text('Edit printer'), findsNothing);
      expect(Navigator.canPop(tester.element(find.text('Sign in'))), isFalse);
      expect(AdminAuthService.refreshToken, isNull);
    },
  );
}
