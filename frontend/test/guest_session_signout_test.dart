// Audit finding F8: signing out ends the browser's guest session unless it
// still owns an order in progress, so paid-order recovery keeps working.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/api_service.dart';
import 'package:frontend/services/session_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _order(String status) => {
  'id': 'ORD-GUEST-1',
  'documentId': 'doc-1',
  'printServerId': 'station-1',
  'status': status,
  'createdAt': '2026-12-04T00:00:00Z',
};

/// Fake backend. Records every request and serves the guest's order list.
MockClient _backend(
  List<http.Request> seen, {
  List<String> statuses = const [],
  int listStatus = 200,
}) => MockClient((request) async {
  seen.add(request);
  final path = request.url.path;
  if (request.method == 'POST' && path.endsWith('/api/sessions')) {
    return http.Response(
      jsonEncode({'token': 'sess_synthetic_guest_token_0001'}),
      201,
    );
  }
  if (request.method == 'GET' && path.endsWith('/api/orders')) {
    if (listStatus != 200) {
      return http.Response('{"error":"UNAVAILABLE"}', listStatus);
    }
    return http.Response(
      jsonEncode([for (final s in statuses) _order(s)]),
      200,
    );
  }
  if (request.method == 'DELETE' && path.endsWith('/api/sessions/current')) {
    return http.Response('{}', 200);
  }
  return http.Response('{}', 404);
});

/// Starts a guest session through the fake backend, then runs sign-out cleanup.
Future<List<http.Request>> _signOut({
  List<String> statuses = const [],
  int listStatus = 200,
}) async {
  // Setup on a healthy backend: the first API call creates and stores the guest session.
  await http.runWithClient(ApiService().listOrders, () => _backend([]));
  expect(ApiService().hasSession, isTrue);
  // Sign-out cleanup against the backend state under test.
  final seen = <http.Request>[];
  await http.runWithClient(
    ApiService().endGuestSessionIfIdle,
    () => _backend(seen, statuses: statuses, listStatus: listStatus),
  );
  return seen;
}

bool _ended(List<http.Request> seen) => seen.any(
  (r) => r.method == 'DELETE' && r.url.path.endsWith('/api/sessions/current'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SessionStore.init();
    // The singleton keeps its stored session between tests; start each one clean.
    if (ApiService().hasSession) {
      await http.runWithClient(ApiService().endSession, () => _backend([]));
    }
  });

  test('Sign-out ends an idle guest session', () async {
    final seen = await _signOut(statuses: ['COMPLETED', 'CANCELLED']);
    expect(_ended(seen), isTrue);
    expect(ApiService().hasSession, isFalse);
  });

  for (final status in [
    'PAID',
    'JOB_QUEUED',
    'WAITING_FOR_OTP',
    'RELEASED',
    'PRINTING',
  ]) {
    test(
      'Sign-out keeps the guest session while an order is $status',
      () async {
        final seen = await _signOut(statuses: ['COMPLETED', status]);
        expect(_ended(seen), isFalse);
        expect(ApiService().hasSession, isTrue);
      },
    );
  }

  test(
    'Sign-out keeps the guest session when orders cannot be checked',
    () async {
      final seen = await _signOut(listStatus: 503);
      expect(_ended(seen), isFalse);
      expect(ApiService().hasSession, isTrue);
    },
  );

  test('Sign-out without a guest session sends no requests', () async {
    final seen = <http.Request>[];
    await http.runWithClient(
      ApiService().endGuestSessionIfIdle,
      () => _backend(seen),
    );
    expect(seen, isEmpty);
  });
}
