import 'dart:js_interop';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:web/web.dart' as web;

@JS('achupporiScanDocument')
external JSPromise<JSArray<JSUint8Array>?> _scan();

// Set by flutter_bootstrap.js to the release's content-hashed asset folder, so
// the scanner URL changes with every build and a CDN cannot serve an old copy.
@JS('achupporiAssetBase')
external JSString? get _assetBase;

Future<void>? _loading;

Future<void> _loadScanner() async {
  final base = _assetBase?.toDart ?? '';
  final script = web.HTMLScriptElement()..src = '${base}scanner/scanner.js';
  final loaded = script.onLoad.first;
  final failed = script.onError.first.then<void>(
    (_) => throw StateError('Scanner unavailable'),
  );
  web.document.head!.append(script);
  try {
    await Future.any<void>([loaded.then<void>((_) {}), failed]);
  } finally {
    script.remove();
  }
}

Future<({Uint8List bytes, int pages})?> scanDocument() async {
  try {
    await (_loading ??= _loadScanner());
  } catch (_) {
    _loading = null;
    rethrow;
  }
  final pages = (await _scan().toDart)?.toDart;
  if (pages == null || pages.isEmpty) return null;

  final document = pw.Document();
  for (final bytes in pages) {
    final image = pw.MemoryImage(bytes.toDart);
    final landscape = image.width! > image.height!;
    document.addPage(
      pw.Page(
        pageFormat: landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(5 * PdfPageFormat.mm),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
  }
  return (bytes: await document.save(), pages: pages.length);
}
