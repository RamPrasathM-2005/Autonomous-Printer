import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/widgets/preview_page_label.dart';

void main() {
  test('One number when the page matches its position', () {
    expect(previewPageLabel(1, 1, 72), 'Page 1 of 72 selected');
  });

  test('Page and position when only some pages are selected', () {
    expect(previewPageLabel(9, 2, 4), 'Page 9 · 2 of 4 selected');
  });
}
