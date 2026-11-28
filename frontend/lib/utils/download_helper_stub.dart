import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'download_cancelled.dart';

Future<void> downloadFileUniversal(Uint8List bytes, String filename) async {
  final mime = filename.endsWith('.pdf')
      ? 'application/pdf'
      : filename.endsWith('.csv')
      ? 'text/csv'
      : 'application/octet-stream';
  final saved = await FilePicker.saveFile(
    fileName: filename,
    bytes: bytes,
    mimeType: mime,
  );
  if (saved == null) throw const DownloadCancelled();
}

void triggerUrlDownloadUniversal(String url, {String? filename}) {
  throw UnsupportedError('URL downloads require a browser.');
}

void openPdfInNewTabUniversal(Uint8List bytes) {
  throw UnsupportedError('Save the PDF to open it on this device.');
}
