import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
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
    await tester.tap(find.text('Upload File'));
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(
      find.text(
        'Select up to 10 more files. Each order is limited to 10 files.',
      ),
      findsOneWidget,
    );
    selection = List.generate(8, (i) => LimitFile(i, () => reads++));
    await tester.tap(find.text('Upload File'));
    await tester.pumpAndSettle();
    expect(reads, 8);
    selection = List.generate(3, (i) => LimitFile(i + 8, () => reads++));
    await tester.ensureVisible(find.text('Upload File'));
    await tester.tap(find.text('Upload File'));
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
