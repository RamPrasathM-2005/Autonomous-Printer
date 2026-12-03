import 'dart:typed_data';

class WebDragDropService {
  static void Function() register({
    required void Function(bool isDragging) onDragStateChange,
    required Future<void> Function(String fileName, Uint8List fileBytes)
    onFileDropped,
  }) {
    return () {};
  }
}
