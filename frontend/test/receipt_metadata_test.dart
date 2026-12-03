import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/order.dart';
import 'package:frontend/widgets/invoice_preview_dialog.dart';
import 'package:frontend/services/api_error.dart';

void main() {
  test('Mixed receipts keep individual ranges and sides; missing prices do not become fees', () {
    final order = PrintOrder.fromJson({
      'amount': 9,
      'print_settings': {
        'sides': 'two-sided-long-edge',
        'items': [
          {
            'filename': 'One.pdf',
            'pages': 2,
            'copies': 1,
            'page_range': '2-3',
            'sides': 'one-sided',
            'amount': 4,
          },
          {
            'filename': 'Two.pdf',
            'pages': 2,
            'copies': 1,
            'sides': 'two-sided-short-edge',
          },
        ],
      },
    });
    final rows = order.invoiceRows;
    expect(rows, hasLength(2));
    expect(rows.first[2], '2-3');
    expect(rows.first[4], 'Single-Sided');
    expect(rows.last[2], 'Not recorded');
    expect(rows.last[4], 'Double-Sided');
    expect(rows.last.last, 'Not recorded');
  });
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
