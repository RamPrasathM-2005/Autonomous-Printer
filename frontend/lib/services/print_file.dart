import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'word_document.dart';
export 'word_document.dart' show wordLayoutMessage;

const printFileExtensions = ['pdf', 'docx', 'jpg', 'jpeg', 'png'];

class PrintFileError implements Exception {
  final String message;
  const PrintFileError(this.message);
}

Future<Uint8List> readPrintFile(PlatformFile file) async {
  if (file.name.toLowerCase().endsWith('.docx') &&
      (await file.length() ?? 0) > wordSizeLimit) {
    throw const PrintFileError('Choose a Word document under 8 MB.');
  }
  return file.readAsBytes();
}

Future<({String name, Uint8List bytes})> preparePrintFile(
  String name,
  Uint8List bytes,
) async {
  if (name.toLowerCase().endsWith('.docx')) {
    try {
      final font = await rootBundle.load('assets/fonts/Manrope-Regular.ttf');
      final pdf = await wordToPdf(bytes, font);
      return (name: '${name.substring(0, name.length - 5)}.pdf', bytes: pdf);
    } on FormatException catch (error) {
      final message = error.message;
      throw PrintFileError(
        message.startsWith('Word') ||
                message.startsWith('For this ') ||
                message.startsWith('Choose')
            ? message
            : 'Unable to read the Word file. Export a PDF from Word.',
      );
    } catch (_) {
      throw const PrintFileError(wordLayoutMessage);
    }
  }
  final problem = validatePrintFile(name, bytes);
  if (problem != null) throw PrintFileError(problem);
  return (name: name, bytes: bytes);
}

// ---------------------------------------------------------------------------
// Security: dangerous extensions that must never be uploaded
// ---------------------------------------------------------------------------
const _kDangerousExtensions = [
  'exe',
  'bat',
  'sh',
  'js',
  'vbs',
  'ps1',
  'psm1',
  'psd1',
  'jar',
  'html',
  'htm',
  'php',
  'py',
  'rb',
  'pl',
  'cmd',
  'com',
  'msi',
  'dll',
  'scr',
  'hta',
  'wsf',
  'wsh',
];

/// Returns a non-null error string if the file fails security checks.
String? validatePrintFile(String filename, List<int> bytes) {
  final ext = filename.contains('.')
      ? filename.split('.').last.toLowerCase()
      : '';

  const allowed = ['pdf', 'jpg', 'jpeg', 'png'];
  if (!allowed.contains(ext)) {
    if (ext == 'doc' || ext == 'docm') {
      return 'Save this Word document as .docx or PDF, then choose it again.';
    }
    if (_kDangerousExtensions.contains(ext)) {
      return '"$filename" is not allowed: potentially dangerous file type.';
    }
    return '"$filename" must be a PDF, DOCX, JPG, or PNG file.';
  }

  if (bytes.length < 4) {
    return '"$filename" appears to be empty or corrupted.';
  }

  if (ext == 'pdf') {
    if (bytes[0] != 0x25 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x44 ||
        bytes[3] != 0x46) {
      return '"$filename" does not appear to be a valid PDF : content mismatch.';
    }
  } else if (ext == 'jpg' || ext == 'jpeg') {
    if (bytes[0] != 0xFF || bytes[1] != 0xD8 || bytes[2] != 0xFF) {
      return '"$filename" does not appear to be a valid JPEG image.';
    }
  } else if (ext == 'png') {
    if (bytes[0] != 0x89 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x4E ||
        bytes[3] != 0x47) {
      return '"$filename" does not appear to be a valid PNG image.';
    }
  }

  return null;
}
