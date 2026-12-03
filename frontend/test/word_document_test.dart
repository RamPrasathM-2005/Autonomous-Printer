import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/word_document.dart';

Uint8List wordFile(String body) {
  final xml = utf8.encode(
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body</w:body></w:document>',
  );
  final zip = Archive()..addFile(ArchiveFile.bytes('word/document.xml', xml));
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Imports paragraphs and table cells as a PDF locally', () async {
    final data = wordFile(
      '<w:p><w:r><w:t>Workshop</w:t></w:r></w:p>'
      '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Room 1</w:t></w:r></w:p></w:tc></w:tr></w:tbl>',
    );
    final bytes = await wordToPdf(
      data,
      await rootBundle.load('assets/fonts/Manrope-Regular.ttf'),
    );
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
  });
  test('Complex layout requests a PDF instead of dropping content', () async {
    final data = wordFile(
      '<w:p><w:r><w:footnoteReference w:id="1"/></w:r></w:p>',
    );
    await expectLater(wordToPdf(data, ByteData(0)), throwsFormatException);
  });
  test(
    'Very long Word documents stop at the print import page limit',
    () async {
      const page = '<w:p><w:r><w:t>Page</w:t><w:br w:type="page"/></w:r></w:p>';
      await expectLater(
        wordToPdf(
          wordFile(page * 151),
          await rootBundle.load('assets/fonts/Manrope-Regular.ttf'),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('150 pages'),
          ),
        ),
      );
    },
  );
  test('Malformed and oversized Word files are rejected', () async {
    for (final data in [Uint8List(2), Uint8List(wordSizeLimit + 1)]) {
      await expectLater(wordToPdf(data, ByteData(0)), throwsFormatException);
    }
  });
}
