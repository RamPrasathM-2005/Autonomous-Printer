import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/screens/upload_screen.dart';

import 'station_fixture.dart';

final class LimitFile extends PlatformFile {
  LimitFile(this.index, this.onRead);
  final int index;
  final VoidCallback onRead;
  @override
  String get name => 'file-$index.pdf';
  @override
  Future<Uint8List> readAsBytes() async {
    onRead();
    return Uint8List.fromList('%PDF sample'.codeUnits);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets(
    'Department filter keeps campus-wide readiness for switching back',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: UploadScreen(
            loadDepartments: () async => [
              {'id': 1, 'code': 'CSE', 'name': 'Computer Science'},
              {'id': 2, 'code': 'LIB', 'name': 'Library'},
            ],
            loadStations: () async => [readyStation(departmentId: 2)],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select Department'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CSE - Computer Science'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No printers available in this department'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Select Department'));
      await tester.pumpAndSettle();
      expect(find.text('1 ready'), findsOneWidget);
      await tester.tap(find.text('LIB - Library'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('LIB - Library (1 printer ready)'),
        findsOneWidget,
      );
    },
  );
  testWidgets('Android scan adds a PDF and cancellation leaves it selected', (
    tester,
  ) async {
    const channel = MethodChannel('achuppori/document_scanner');
    final messenger = tester.binding.defaultBinaryMessenger;
    var requests = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'scan');
      if (++requests > 1) return null;
      return {'pages': 2, 'bytes': Uint8List.fromList('%PDF-1.4'.codeUnits)};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: UploadScreen(
          loadDepartments: () async => [],
          loadStations: () async => [readyStation()],
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      expect(find.text('Scan pages'), findsNothing);
      await tester.ensureVisible(find.text('Add document'));
      await tester.tap(find.text('Add document'));
      await tester.pumpAndSettle();
      expect(find.text('Choose files'), findsOneWidget);
      await tester.tap(find.text('Scan pages'));
      await tester.pumpAndSettle();
      expect(find.text('Scan 1.pdf'), findsOneWidget);
      expect(find.byTooltip('Save PDF'), findsOneWidget);
    }
    expect(requests, 2);
  });

  testWidgets('Oversized selection is rejected before reading or uploading', (
    tester,
  ) async {
    var reads = 0;
    var selection = List.generate(18, (i) => LimitFile(i, () => reads++));
    await tester.pumpWidget(
      MaterialApp(
        home: UploadScreen(
          loadDepartments: () async => [],
          loadStations: () async => [readyStation()],
          pickFiles: () async => selection,
          uploadDocument: (_, _) async =>
              throw StateError('No upload should start'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Up to 10 files per order'), findsOneWidget);
    await tester.tap(find.text('Add document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose files'));
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(
      find.text(
        'Select up to 10 more files. Each order is limited to 10 files.',
      ),
      findsOneWidget,
    );
    selection = List.generate(8, (i) => LimitFile(i, () => reads++));
    await tester.tap(find.text('Add document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose files'));
    await tester.pumpAndSettle();
    expect(reads, 8);
    selection = List.generate(3, (i) => LimitFile(i + 8, () => reads++));
    await tester.ensureVisible(find.text('Add document'));
    await tester.tap(find.text('Add document'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose files'));
    await tester.pumpAndSettle();
    expect(reads, 8);
    expect(
      find.text(
        'Select up to 2 more files. Each order is limited to 10 files.',
      ),
      findsOneWidget,
    );
    expect(find.text('file-8.pdf'), findsNothing);
  });
}
