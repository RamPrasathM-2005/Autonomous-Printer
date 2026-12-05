import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/messages.dart';
import 'package:frontend/models/print_server.dart';
import 'package:frontend/widgets/station_status_bar.dart';

PrintServer station(
  String id, {
  String status = 'ONLINE',
  List<Map<String, dynamic>>? printers,
}) => PrintServer.fromJson({
  'id': id,
  'name': '$id station',
  'department_id': 1,
  'status': status,
  'printers':
      printers ??
      [
        {
          'id': '$id-bw',
          'cups_printer_name': '$id-bw',
          'is_active': true,
          'is_enabled': true,
          'supports_color': false,
          'printer_status': 'READY',
        },
      ],
});

void main() {
  test('A station is ready only when a printer is ready', () {
    expect(stationStatus(station('a')).ready, isTrue);
    expect(
      stationStatus(station('b', status: 'OFFLINE')).label,
      AppMessages.offline,
    );
    expect(
      stationStatus(station('c', status: 'MAINTENANCE')).label,
      AppMessages.maintenance,
    );
    expect(
      stationStatus(station('d', printers: [])).label,
      AppMessages.noPrinter,
    );
    final notReady = stationStatus(
      station(
        'e',
        printers: [
          {
            'id': 'e-bw',
            'cups_printer_name': 'e-bw',
            'is_active': true,
            'is_enabled': true,
            'supports_color': false,
            'printer_status': 'OFFLINE',
          },
        ],
      ),
    );
    expect(notReady.ready, isFalse);
    expect(notReady.detail, AppMessages.stationPrinterNotReady);
  });

  testWidgets('Front page lists departments and station readiness', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StationStatusBar(
            loadDepartments: () async => [
              {'id': 1, 'code': 'CSE', 'name': 'Computer Science'},
            ],
            loadStations: () async => [
              station('ready'),
              station('down', status: 'OFFLINE'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('${AppMessages.allDepartments} ${AppMessages.onlineCount(1)}'),
      findsOneWidget,
    );
    await tester.tap(find.byType(PopupMenuButton<int>));
    await tester.pumpAndSettle();
    expect(find.text(AppMessages.readyCount(1, 2)), findsOneWidget);
    expect(find.text('1 ready'), findsOneWidget);
    await tester.tap(find.text('CSE - Computer Science'));
    await tester.pumpAndSettle();
    expect(
      find.text('CSE - Computer Science ${AppMessages.onlineCount(1)}'),
      findsOneWidget,
    );
  });
}
