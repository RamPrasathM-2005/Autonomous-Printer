import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/models/order.dart';
import 'package:frontend/screens/otp_release_screen.dart';
import 'package:frontend/services/order_recovery_service.dart';
import 'package:frontend/widgets/otp_display.dart';

void main() {
  for (final expiry in [null, '2000-01-01T00:00:00Z']) {
    testWidgets(
      'Release code screen displays validity for expiry $expiry',
      (tester) async {
        final otp = OrderOtp.fromJson({
          'orderId': 'permanent-order',
          'otp': '123456',
          'expiresAt': expiry,
          'selectedPrinter': 'HP_LaserJet_400_M401dn_F36EC0',
          'printerSelectionLocked': true,
        });
        var status = 'WAITING_FOR_OTP';
        PrintOrder currentOrder() => PrintOrder(
          id: 'permanent-order',
          documentId: 'doc',
          printServerId: 'station',
          printSettings: PrintSettings(),
          totalPages: 1,
          copies: 1,
          amount: 2,
          currency: 'INR',
          status: status,
          createdAt: '2026-10-06T10:00:00Z',
        );
        addTearDown(OrderRecoveryService().clearAll);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: OtpReleaseScreen(
              orderId: 'permanent-order',
              loadOrder: () async => currentOrder(),
              loadOtp: () async => otp,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(expiry == null ? 'Valid until printed' : 'Issuing a new code...'), findsOneWidget);
        expect(find.text('Expired'), findsNothing);
        expect(find.text('00:00'), findsNothing);
        await tester.pump(const Duration(minutes: 20));
        await tester.pump();
        expect(find.text(expiry == null ? 'Valid until printed' : 'Issuing a new code...'), findsOneWidget);
        expect(find.text('Expired'), findsNothing);
        status = 'COMPLETED';
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('No expiry'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  PrintOrder waitingOrder({String? errorCode, String? errorMessage}) => PrintOrder(
    id: 'paid-order', documentId: 'doc', printServerId: 'station',
    printSettings: PrintSettings(), totalPages: 1, copies: 1, amount: 2,
    currency: 'INR', status: 'WAITING_FOR_OTP', createdAt: '',
    errorCode: errorCode, errorMessage: errorMessage,
  );

  testWidgets('Current code shows when it will be replaced', (tester) async {
    addTearDown(OrderRecoveryService().clearAll);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: OtpReleaseScreen(
        orderId: 'paid-order',
        loadOrder: () async => waitingOrder(),
        loadOtp: () async => OrderOtp.fromJson({
          'orderId': 'paid-order', 'otp': '123456',
          'expiresAt': DateTime.now().toUtc().add(const Duration(hours: 20)).toIso8601String(),
          'selectedPrinter': 'HP_LaserJet_400_M401dn_F36EC0',
          'printerSelectionLocked': true,
        }),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Code changes after'), findsOneWidget);
    expect(find.text('123456'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Missing document hides the code and offers recovery', (tester) async {
    addTearDown(OrderRecoveryService().clearAll);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: OtpReleaseScreen(
        orderId: 'paid-order',
        loadOrder: () async => waitingOrder(
          errorCode: 'DOCUMENT_MISSING',
          errorMessage: 'Document unavailable. Upload the same file again, or cancel for a full refund.',
        ),
        loadOtp: () async => OrderOtp.fromJson({
          'orderId': 'paid-order', 'otp': '123456',
          'selectedPrinter': 'HP_LaserJet_400_M401dn_F36EC0',
          'printerSelectionLocked': true,
        }),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Upload Same File'), findsOneWidget);
    expect(find.text('Cancel Order & Request Refund'), findsOneWidget);
    expect(find.text('123456'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Offline printing shows attention and recovers to completion', (tester) async {
    var offline = true;
    var complete = false;
    addTearDown(OrderRecoveryService().clearAll);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: OtpReleaseScreen(
        orderId: 'offline-order',
        loadOrder: () async => PrintOrder(
          id: 'offline-order', documentId: 'doc', printServerId: 'station',
          printSettings: PrintSettings(), totalPages: 1, copies: 1, amount: 2,
          currency: 'INR', status: complete ? 'COMPLETED' : 'PRINTING', createdAt: '',
          errorCode: offline ? 'PRINTER_OFFLINE' : null,
          errorMessage: offline ? 'Printer offline. Waiting for it to reconnect.' : null,
        ),
        loadOtp: () async => OrderOtp.fromJson({'orderId': 'offline-order', 'otp': '123456'}),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Printing paused'), findsOneWidget);
    expect(find.text('Printing...'), findsNothing);
    offline = false;
    complete = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Print Complete'), findsOneWidget);
    expect(find.text('Printing paused'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Shared release-code card describes validity without expiry', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OtpDisplayCard(otp: '123456')),
      ),
    );
    expect(
      find.text('Open your paid order again to renew an expired code.'),
      findsOneWidget,
    );
    expect(find.textContaining('Expires:'), findsNothing);
  });
}
