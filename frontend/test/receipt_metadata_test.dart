import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/order.dart';
import 'package:frontend/widgets/invoice_preview_dialog.dart';
import 'package:frontend/services/api_error.dart';

void main() {
  for (final category in ['upload', 'scan']) {
    testWidgets(
      'Reopened invoice shows filename and $category category without upload cache',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final order = PrintOrder.fromJson({
          'id': 'receipt-order',
          'documentId': 'doc',
          'printServerId': 'station',
          'printSettings': {
            'document_filename': 'Question Bank.pdf',
            'source_category': category,
          },
          'status': 'WAITING_FOR_OTP',
          'totalPages': 10,
          'copies': 1,
          'amount': 20,
          'currency': 'INR',
          'createdAt': '2026-11-26T10:00:00Z',
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: InvoicePreviewDialog(order: order)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Question Bank.pdf'), findsOneWidget);
        expect(find.text('Print Document Order'), findsNothing);
        expect(find.text('Category'), findsOneWidget);
        expect(
          find.text(category == 'scan' ? 'Scan & Print' : 'Upload & Print'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  test('Payment status checks distinguish authorization from failure and unavailable provider', () {
    expect(
      paymentStatusMessage({'status': 'AUTHORIZED'}),
      contains('Do not pay again'),
    );
    expect(
      paymentStatusMessage({'status': 'FAILED'}),
      contains('reports that this payment failed'),
    );
    expect(
      paymentStatusMessage({'status': 'NOT_STARTED'}),
      contains('Checkout has not started'),
    );
    expect(
      ApiError.fromCode('GATEWAY_UNAVAILABLE').message,
      contains('status is unknown'),
    );
  });
}
