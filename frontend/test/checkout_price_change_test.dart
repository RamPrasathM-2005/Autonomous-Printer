import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/api_config.dart';
import 'package:frontend/models/document.dart';
import 'package:frontend/models/pricing.dart';
import 'package:frontend/screens/order_summary_screen.dart';
import 'package:frontend/services/customer_auth_service.dart';
import 'package:frontend/services/order_recovery_service.dart';
import 'package:frontend/services/session_store.dart';
import 'package:frontend/widgets/checkout_motion.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'station_fixture.dart';

void main() {
  final student = {'id': 1, 'role': 'USER', 'is_active': true};
  setUp(() async {
    await writeSessionValue('student_auth_user_profile', jsonEncode(student));
    await writeSessionValue('student_auth_access_token', 'test.e30.fixture');
    await writeSessionValue(
      'customer-session:${ApiConfig.backendUrl}',
      '{"token":"sess_browser_cookie_reference"}',
    );
  });
  testWidgets(
    'A changed price needs confirmation before a payment is created',
    (tester) async {
      var orders = 0;
      var payments = 0;
      var status = 'PENDING';
      await http.runWithClient(
        () async {
          await CustomerAuthService().init();
          expect(CustomerAuthService().isLoggedIn, isTrue);
          addTearDown(CustomerAuthService().logout);
          addTearDown(OrderRecoveryService().clearAll);
          final doc = UploadedDocument(
            documentId: 'doc',
            originalFilename: 'test.pdf',
            pages: 1,
            size: 1200,
            status: 'ACTIVE',
          );
          await tester.pumpWidget(
            MaterialApp(
              home: OrderSummaryScreen(
                configs: [
                  DocumentPrintConfig(
                    document: doc,
                    pricing: const PrintPricing(
                      monochromeRate: 2,
                      colorRate: 10,
                      baseFee: 0,
                    ),
                  ),
                ],
                loadDepartments: () async => [],
                loadStations: () async => [readyStation()],
                primaryDocument: doc,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('₹2.00'), findsWidgets);
          unawaited(
            tester.widget<SlideToPay>(find.byType(SlideToPay)).onConfirm(),
          );
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
          expect(orders, 1);
          expect(payments, 0);
          expect(find.text('₹1.00'), findsWidgets);
          expect(find.text('₹2.00'), findsNothing);
          expect(
            find.text('The price changed. Review the new total before paying.'),
            findsOneWidget,
          );
          unawaited(
            tester.widget<SlideToPay>(find.byType(SlideToPay)).onConfirm(),
          );
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
          expect(orders, 1);
          expect(payments, 1);
          expect(find.text('Checkout unavailable'), findsOneWidget);
          expect(
            find.textContaining('provider could not be reached'),
            findsOneWidget,
          );
          expect(find.textContaining('private diagnostic'), findsNothing);
          expect(
            tester.widget<SlideToPay>(find.byType(SlideToPay)).enabled,
            isFalse,
          );
          for (final outcome in ['PENDING', 'FAILED']) {
            status = outcome;
            final check = find.text('Check payment status');
            await tester.ensureVisible(check);
            await tester.tap(check);
            await tester.pumpAndSettle();
            final failed = status == 'FAILED';
            expect(
              find.text(failed ? 'Payment failed' : 'Payment pending'),
              findsOneWidget,
            );
            expect(
              find.byIcon(
                failed ? Icons.warning_amber_rounded : Icons.schedule,
              ),
              findsWidgets,
            );
            expect(
              tester.widget<SlideToPay>(find.byType(SlideToPay)).enabled,
              failed,
            );
            expect(payments, 1);
          }
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/auth/me')) {
            return http.Response(jsonEncode(student), 200);
          }
          if (path.endsWith('/sessions')) {
            return http.Response('{"token":"test-session"}', 201);
          }
          if (path.endsWith('/api/orders') && request.method == 'POST') {
            orders++;
            return http.Response(
              jsonEncode({
                'id': 'order-repriced',
                'amount': 1,
                'status': 'CREATED',
                'printSettings': {
                  'base_fee': 0,
                  'document_filename': 'test.pdf',
                },
              }),
              201,
            );
          }
          if (path.endsWith('/payments/reconcile')) {
            return http.Response(
              jsonEncode({
                'status': status,
                'orderStatus': 'CREATED',
                'paid': false,
              }),
              200,
            );
          }
          if (path.endsWith('/orders/order-repriced')) {
            return http.Response(
              '{"id":"order-repriced","status":"CREATED","amount":1}',
              200,
            );
          }
          if (path.endsWith('/payments/create')) {
            payments++;
            return http.Response(
              '{"error":"GATEWAY_UNAVAILABLE","message":"private diagnostic"}',
              502,
            );
          }
          return http.Response('{}', 404);
        }),
      );
    },
  );
}
