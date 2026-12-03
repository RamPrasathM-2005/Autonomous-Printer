import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/document.dart';
import 'package:frontend/models/order.dart';
import 'package:frontend/models/pricing.dart';
import 'package:frontend/screens/document_editor_screen.dart';
import 'package:frontend/screens/upload_screen.dart';
import 'package:frontend/widgets/invoice_preview_dialog.dart';

void main() {
  final document = UploadedDocument(
    documentId: 'doc',
    originalFilename: 'Notes.pdf',
    pages: 3,
    size: 500,
    status: 'UPLOADED',
  );
  const pricing = PrintPricing(monochromeRate: 3.25, colorRate: 10, baseFee: 4);

  test(
    'Ranges reject malformed, empty, partial and out-of-bounds selections',
    () {
      for (final range in ['', '99-105', '1,99', '3-1', '1-2-3', '1,,2']) {
        expect(
          DocumentPrintConfig(
            document: document,
            rangeOption: 'custom',
            customRange: range,
          ).previewPages,
          isEmpty,
          reason: range,
        );
      }
      final config = DocumentPrintConfig(
        document: document,
        rangeOption: 'custom',
        customRange: '1-2,2,3',
        copies: 2,
        pricing: pricing,
      );
      expect(config.previewPages, [1, 2, 3]);
      expect(config.estimatedCost, 19.5);
    },
  );

  test('Invoice rows use charged amounts and include one service fee', () {
    final order = PrintOrder.fromJson({
      'id': 'order',
      'amount': 23.5,
      'total_pages': 3,
      'copies': 2,
      'print_settings': {'document_filename': 'Notes.pdf', 'base_fee': 4},
    });
    expect(order.receiptItems.single.filename, 'Notes.pdf');
    expect(order.invoiceRows.first[7], 'Rs 3.25');
    expect(order.invoiceRows.first.last, 'Rs 19.50');
    expect(order.invoiceRows.last.last, 'Rs 4.00');
  });

  test('Legacy receipts do not invent an unknown historical rate', () {
    final order = PrintOrder.fromJson({
      'id': 'legacy',
      'amount': 23.5,
      'total_pages': 3,
      'copies': 2,
    });
    expect(order.invoiceRows.first[7], 'Not recorded');
    expect(order.invoiceRows.first.last, 'Rs 23.50');
  });

  testWidgets(
    'Reset stays in the editor and restores current global defaults',
    (tester) async {
      final defaults = DocumentPrintConfig(
        document: document,
        isColor: true,
        copies: 3,
        pricing: pricing,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: DocumentEditorScreen(
            initialConfig: defaults.copyWith(isColor: false, copies: 8),
            defaultConfig: defaults,
          ),
        ),
      );
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.byType(DocumentEditorScreen), findsOneWidget);
      expect(find.text('3'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Empty station catalog cannot proceed', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UploadScreen(
          loadDepartments: () async => [],
          loadStations: () async => [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No printers are available right now.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('Narrow invoice supports long customer metadata', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final order = PrintOrder.fromJson({
      'id': 'order',
      'amount': 10,
      'total_pages': 5,
      'print_settings': {'document_filename': 'Notes.pdf'},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InvoicePreviewDialog(
            order: order,
            userName: 'A very long customer name for layout verification',
            userEmail: 'long.customer.address.for.verification@example.com',
            location: 'Department of Computer Science and Engineering',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
