import 'package:flutter/services.dart';

const _scanner = MethodChannel('achuppori/document_scanner');

Future<({Uint8List bytes, int pages})?> scanDocument() async {
  final result = await _scanner.invokeMapMethod<String, dynamic>('scan');
  if (result == null) return null;
  return (bytes: result['bytes'] as Uint8List, pages: result['pages'] as int);
}
