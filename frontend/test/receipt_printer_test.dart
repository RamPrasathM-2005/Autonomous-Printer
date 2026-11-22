import 'package:frontend/services/session_store.dart';
import 'package:frontend/config/api_config.dart';
import 'package:frontend/widgets/checkout_motion.dart';

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/screens/payment_screen.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/models/order.dart';
import 'package:frontend/screens/otp_release_screen.dart';
import 'package:frontend/services/order_recovery_service.dart';
import 'package:frontend/widgets/receipt_printer.dart';

import 'ui_review_capture.dart';

void main() {
  setUpAll(() async {
    for (final family in ['Manrope', 'Roboto', 'Ahem', 'monospace']) {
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

  PrintOrder order(String status, {bool locked = true}) => PrintOrder(
    id: 'ORDER-2026-001234567890',
    documentId: 'doc',
    printServerId: 'station',
    printSettings: PrintSettings(
      cupsPrinterName: locked ? 'Library' : null,
      printerSelectionLocked: locked,
      items: const [
        PrintLineItem(
          filename: 'Computer science laboratory report.pdf',
          pages: 6,
          copies: 1,
          colour: false,
          amount: '12.00',
        ),
      ],
    ),
    totalPages: 6,
    copies: 1,
    amount: 12,
    currency: 'INR',
    status: status,
    createdAt: '',
  );

  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets('Receipt fits $width and code disappears when released', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(OrderRecoveryService().clearAll);
      var status = 'WAITING_FOR_OTP';
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.userTheme,
            home: OtpReleaseScreen(
              orderId: 'receipt-test',
              loadOrder: () async => order(status),
              loadOtp: () async => OrderOtp.fromJson({
                'orderId': 'receipt-test',
                'otp': '123456',
                'selectedPrinter': 'Library',
                'printerSelectionLocked': true,
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('123456'), findsOneWidget);
      expect(find.text('Payment confirmed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, boundary, 'receipt-${width.toInt()}');
      status = 'RELEASED';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('123456'), findsNothing);
      expect(find.text('Copy OTP'), findsNothing);
      expect(find.text('Queued for printing'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      status = 'PRINTING';
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      final progress = find.byType(LinearProgressIndicator);
      expect(tester.widget<LinearProgressIndicator>(progress).value, isNull);

      status = 'COMPLETED';
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tester.widget<LinearProgressIndicator>(progress).value, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final status in [
    'UNPAID',
    'FAILED',
    'EXPIRED',
    'CANCELLED',
    'REFUNDED',
    'WAITING_FOR_OTP',
  ]) {
    testWidgets('$status without printer lock cannot reveal code', (
      tester,
    ) async {
      addTearDown(OrderRecoveryService().clearAll);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.userTheme,
          home: OtpReleaseScreen(
            orderId: 'receipt-test',
            loadOrder: () async => order(status, locked: false),
            loadOtp: () async =>
                OrderOtp.fromJson({'orderId': 'receipt-test', 'otp': '123456'}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('123456'), findsNothing);
      expect(find.text('Copy OTP'), findsNothing);
      if (status != 'WAITING_FOR_OTP') {
        expect(find.text('Payment confirmed'), findsNothing);
        expect(find.text('PRINT CONFIRMATION'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'Pending payment never feeds paper and failed check restores controls',
    (tester) async {
      addTearDown(OrderRecoveryService().clearAll);
      final response = Completer<http.Response>();
      final mutations = <String>[];
      await SessionStore.write(
        'customer-session:${ApiConfig.backendUrl}',
        '{"token":"receipt-test-session"}',
      );
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.userTheme,
              home: PaymentScreen(order: order('CREATED', locked: false)),
            ),
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Check payment status'));
          await tester.tap(find.text('Check payment status'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text('Checking payment'), findsOneWidget);
          expect(find.byType(CheckoutOverlay), findsOneWidget);
          expect(find.byType(ReceiptPrinter), findsNothing);
          expect(find.text('PRINT CONFIRMATION'), findsNothing);
          expect(find.text('123456'), findsNothing);
          response.complete(
            http.Response('{"detail":"Payment status unavailable"}', 503),
          );
          await tester.pumpAndSettle();
          expect(find.text('Check payment status'), findsOneWidget);
          expect(find.byType(ReceiptPrinter), findsNothing);
          expect(mutations, [
            '/api/payments/reconcile',
            '/api/payments/reconcile',
          ]);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/api/sessions')) {
            return http.Response('{"token":"receipt-test-session"}', 200);
          }
          if (request.method == 'POST') {
            mutations.add(
              request.url.path.substring(request.url.path.indexOf('/api/')),
            );
            if (mutations.length == 1) {
              return http.Response('{"detail":"Status unavailable"}', 503);
            }
            return response.future;
          }
          return http.Response('{"paymentMode":"test"}', 200);
        }),
      );
    },
  );

  testWidgets(
    'Upward printer feed runs once, respects reduced motion, and processing hides order details',
    (tester) async {
      Widget shell({
        bool reduced = false,
        bool processing = false,
        String status = 'Payment confirmed',
      }) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Scaffold(
            body: SingleChildScrollView(
              child: ReceiptPrinter(
                amount: 'INR 12.00',
                status: status,
                processing: processing,
                receipt: processing
                    ? null
                    : const SizedBox(height: 300, child: Text('Receipt')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(shell());
      await tester.pump(const Duration(milliseconds: 850));
      final reveal = find.byKey(const ValueKey('document-reveal'));
      final paper = find.byKey(const ValueKey('upward-paper-feed'));
      expect(
        tester.widget<FractionalTranslation>(paper).translation.dy,
        allOf(greaterThan(0), lessThan(1)),
      );
      expect(
        tester.widget<Opacity>(reveal).opacity,
        allOf(greaterThan(0), lessThan(1)),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FractionalTranslation>(paper).translation.dy, 0);
      expect(tester.widget<Opacity>(reveal).opacity, 1);
      await tester.pumpWidget(shell(status: 'Ready for release'));
      expect(tester.widget<Opacity>(reveal).opacity, 1);
      await tester.pumpWidget(shell(processing: true, reduced: true));
      expect(find.text('Receipt'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pumpWidget(shell(reduced: true));
      expect(tester.widget<Opacity>(reveal).opacity, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
