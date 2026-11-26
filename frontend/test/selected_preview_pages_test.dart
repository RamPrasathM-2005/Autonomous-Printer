import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/document.dart';

void main() {
  final document = UploadedDocument(
    documentId: 'preview',
    originalFilename: 'test.pdf',
    pages: 134,
    size: 100,
    status: 'ACTIVE',
  );
  test('Custom preview uses selected source pages without duplicates', () {
    final config = DocumentPrintConfig(
      document: document,
      rangeOption: 'custom',
      customRange: '1-2,2,5',
    );
    expect(config.previewPages, [1, 2, 5]);
    expect(config.calculatedPages, 3);
    config.customRange = '133-134';
    expect(config.previewPages, [133, 134]);
  });
  test('Odd and even previews preserve source page numbers', () {
    final config = DocumentPrintConfig(document: document, rangeOption: 'even');
    expect(config.previewPages.first, 2);
    expect(config.previewPages.last, 134);
    expect(config.previewPages.length, 67);
    config.rangeOption = 'odd';
    expect(config.previewPages.first, 1);
    expect(config.previewPages.last, 133);
  });
}
