import 'package:frontend/models/pricing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/document.dart';
import 'package:frontend/screens/order_summary_screen.dart';
import 'package:frontend/screens/help_screen.dart';
import 'package:frontend/widgets/checkout_motion.dart';

import 'station_fixture.dart';

void main() {
  testWidgets('File limit is visible and clears when extra file is removed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final docs = List.generate(
      11,
      (i) => UploadedDocument(
        documentId: 'doc-$i',
        originalFilename: 'file-$i.pdf',
        pages: 1,
        size: 100,
        status: 'UPLOADED',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: OrderSummaryScreen(
          configs: docs.map((d) => DocumentPrintConfig(document: d)).toList(),
          loadDepartments: () async => [],
          loadStations: () async => [readyStation()],
          primaryDocument: docs.first,
        ),
      ),
    );
    await tester.pumpAndSettle();
    const message =
        'An order can contain up to 10 files. Remove extra files or split them into separate orders.';
    expect(find.text(message), findsOneWidget);
    expect(tester.widget<SlideToPay>(find.byType(SlideToPay)).enabled, isFalse);
    await tester.tap(find.byTooltip('Remove file').first);
    await tester.pumpAndSettle();
    expect(find.text(message), findsNothing);
    expect(tester.widget<SlideToPay>(find.byType(SlideToPay)).enabled, isTrue);
  });
  for (final width in [360.0, 1280.0]) {
    testWidgets('Order review and removal at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final docs = List.generate(
        2,
        (i) => UploadedDocument(
          documentId: 'doc-$i',
          originalFilename: 'Long document filename $i.pdf',
          pages: 3,
          size: 1200,
          status: 'UPLOADED',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: OrderSummaryScreen(
            configs: docs
                .map(
                  (d) => DocumentPrintConfig(
                    document: d,
                    copies: 2,
                    pricing: const PrintPricing(
                      monochromeRate: 2,
                      colorRate: 10,
                      baseFee: 0,
                    ),
                  ),
                )
                .toList(),
            loadDepartments: () async => [],
            loadStations: () async => [readyStation()],
            primaryDocument: docs.first,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Review Your Order'), findsOneWidget);
      expect(find.text('Slide to pay'), findsOneWidget);
      expect(find.text('\u20b924.00'), findsWidgets);

      await tester.tap(find.byTooltip('Remove file').first);
      await tester.pumpAndSettle();
      expect(find.text('Slide to pay'), findsOneWidget);
      expect(find.text('\u20b912.00'), findsWidgets);
      expect(find.text(docs.first.filename), findsNothing);
      final remove = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Remove file',
        ),
      );
      expect(remove.onPressed, isNull);
      await tester.tap(find.text('Help'));
      await tester.pumpAndSettle();
      expect(find.byType(HelpScreen), findsOneWidget);
    });
  }
}
