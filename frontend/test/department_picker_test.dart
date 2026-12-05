import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/api_config.dart';
import 'package:frontend/config/messages.dart';
import 'package:frontend/models/document.dart';
import 'package:frontend/models/print_server.dart';
import 'package:frontend/models/pricing.dart';
import 'package:frontend/screens/order_summary_screen.dart';
import 'package:frontend/widgets/checkout_motion.dart';
import 'package:frontend/widgets/department_picker.dart';

PrintServer station(String id, int dept, {required bool colour}) =>
    PrintServer.fromJson({
      'id': id,
      'name': id,
      'department_id': dept,
      'status': 'ONLINE',
      'printers': [
        {
          'id': '$id-p',
          'cups_printer_name': '$id-q',
          'display_name': '$id printer',
          'is_active': true,
          'is_enabled': true,
          'supports_color': colour,
          'supports_duplex': true,
          'printer_status': 'READY',
        },
      ],
    });

const departments = [
  {'id': 1, 'code': 'ART', 'name': 'Design'},
  {'id': 2, 'code': 'LIB', 'name': 'Library'},
];

void main() {
  test('Options match printer type and prefer the scanned station', () {
    final stations = [
      station('art', 1, colour: true),
      station('lib-a', 2, colour: false),
      station('lib-b', 2, colour: false),
    ];
    final mono = buildDepartmentOptions(
      departments: departments,
      stations: stations,
      colour: false,
      duplex: false,
      preferredStationId: 'lib-b',
    );
    expect(mono.first.ready, isFalse);
    expect(mono.first.status, 'No B&W');
    expect(mono.last.station?.id, 'lib-b');
    final colour = buildDepartmentOptions(
      departments: departments,
      stations: stations,
      colour: true,
      duplex: false,
    );
    expect(colour.first.station?.id, 'art');
    expect(colour.last.problem, AppMessages.noColourPrinter);
  });

  Future<void> pumpSummary(
    WidgetTester tester,
    List<PrintServer> stations, {
    bool colour = false,
  }) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final doc = UploadedDocument(
      documentId: 'doc',
      originalFilename: 'notes.pdf',
      pages: 1,
      size: 100,
      status: 'ACTIVE',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: OrderSummaryScreen(
          configs: [
            DocumentPrintConfig(
              document: doc,
              isColor: colour,
              pricing: const PrintPricing(
                monochromeRate: 2,
                colorRate: 10,
                baseFee: 0,
              ),
            ),
          ],
          primaryDocument: doc,
          loadDepartments: () async => departments,
          loadStations: () async => stations,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool slideEnabled(WidgetTester tester) =>
      tester.widget<SlideToPay>(find.byType(SlideToPay)).enabled;

  testWidgets('Department must be chosen and must fit the order', (
    tester,
  ) async {
    await pumpSummary(tester, [
      station('art', 1, colour: true),
      station('lib', 2, colour: false),
    ]);
    expect(find.text('Select department'), findsOneWidget);
    expect(slideEnabled(tester), isFalse);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ART - Design').last);
    await tester.pumpAndSettle();
    expect(find.text(AppMessages.noBwPrinter), findsOneWidget);
    expect(slideEnabled(tester), isFalse);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LIB - Library').last);
    await tester.pumpAndSettle();
    expect(find.text(AppMessages.noBwPrinter), findsNothing);
    expect(slideEnabled(tester), isTrue);
  });

  testWidgets('Front-page department is chosen on the summary', (
    tester,
  ) async {
    ApiConfig.selectedDepartmentId = 2;
    ApiConfig.selectedStationId = 'art';
    addTearDown(() {
      ApiConfig.selectedDepartmentId = null;
      ApiConfig.selectedStationId = null;
    });
    await pumpSummary(tester, [
      station('art', 1, colour: false),
      station('lib', 2, colour: false),
    ]);
    expect(find.text('LIB - Library'), findsOneWidget);
    expect(slideEnabled(tester), isTrue);
  });

  testWidgets('No stations keeps payment disabled', (tester) async {
    await pumpSummary(tester, []);
    expect(find.text('No printers are available right now.'), findsOneWidget);
    expect(slideEnabled(tester), isFalse);
  });
}
