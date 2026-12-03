import 'dart:js_interop';
import 'dart:typed_data';

@JS('initWebDragDrop')
external void _initWebDragDrop(JSFunction onStateChange, JSFunction onFileDrop);

@JS('clearWebDragDrop')
external void _clearWebDragDrop(JSFunction owner);

class WebDragDropService {
  static void Function() register({
    required void Function(bool isDragging) onDragStateChange,
    required Future<void> Function(String fileName, Uint8List fileBytes)
    onFileDropped,
  }) {
    try {
      final jsStateChange = ((JSBoolean isDragging) {
        onDragStateChange(isDragging.toDart);
      }).toJS;

      final jsFileDrop = ((JSString name, JSUint8Array bytes) {
        return onFileDropped(name.toDart, bytes.toDart).toJS;
      }).toJS;

      _initWebDragDrop(jsStateChange, jsFileDrop);
      return () => _clearWebDragDrop(jsFileDrop);
    } catch (_) {
      return () {};
    }
  }
}
