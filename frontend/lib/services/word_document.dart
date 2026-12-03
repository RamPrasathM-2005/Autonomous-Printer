import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:xml/xml.dart';

const wordLayoutMessage =
    'For this Word layout, export a PDF from Word and add it here.';
const wordSizeLimit = 8 * 1024 * 1024;

// Limit actual inflated bytes as well as the size declared in the directory.
class _LimitedOutput extends OutputMemoryStream {
  final int limit;
  _LimitedOutput(this.limit);

  void _check(int count) {
    if (count < 0 || length + count > limit) {
      throw const FormatException(
        'Word document is too large. Export it as a PDF.',
      );
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

// Reflow paragraphs, tables and inline pictures into a local print PDF. No external relationships are resolved.
Future<Uint8List> wordToPdf(Uint8List bytes, ByteData font) async {
  if (bytes.length > wordSizeLimit) {
    throw const FormatException('Choose a Word document under 8 MB.');
  }
  final directory = ZipDirectory()..read(InputMemoryStream(bytes));
  final headers = directory.fileHeaders;
  if (headers.length > 512 ||
      headers.any(
        (h) =>
            h.filename.endsWith('vbaProject.bin') ||
            h.filename.startsWith('word/embeddings/'),
      )) {
    throw const FormatException(wordLayoutMessage);
  }
  int expandedBytes = 0;
  Uint8List readPart(String name, int limit) {
    final part = headers.where((h) => h.filename == name).singleOrNull;
    if (part == null ||
        part.file == null ||
        ![0, 8].contains(part.compressionMethod) ||
        part.generalPurposeBitFlag.isOdd ||
        part.uncompressedSize > limit ||
        expandedBytes + part.uncompressedSize > 16 * 1024 * 1024) {
      throw const FormatException(wordLayoutMessage);
    }
    final compressed = part.file!.getRawContent();
    final out = _LimitedOutput(part.uncompressedSize);
    if (part.compressionMethod == 8) {
      Inflate.stream(InputMemoryStream(compressed), output: out);
    } else {
      out.writeBytes(compressed);
    }
    if (out.length != part.uncompressedSize ||
        getCrc32(out.getBytes()) != part.crc32) {
      throw const FormatException('The Word document is damaged.');
    }
    expandedBytes += out.length;
    return out.getBytes();
  }

  XmlElement readXml(String name) {
    final source = utf8.decode(readPart(name, 2 * 1024 * 1024));
    if (source.contains('<!DOCTYPE') || source.contains('<!ENTITY')) {
      throw const FormatException(wordLayoutMessage);
    }
    return XmlDocument.parse(source).rootElement;
  }

  final root = readXml('word/document.xml');
  final body = root.childElements
      .where((e) => e.localName == 'body')
      .singleOrNull;
  if (root.localName != 'document' || body == null) {
    throw const FormatException('Invalid Word document.');
  }
  const unsupported = {
    'anchor',
    'pict',
    'object',
    'altChunk',
    'footnoteReference',
    'endnoteReference',
    'headerReference',
    'footerReference',
    'oMath',
    'oMathPara',
    'fldChar',
    'fldSimple',
    'numPr',
    'ins',
    'del',
    'sdt',
  };
  if (body.descendantElements.any((e) => unsupported.contains(e.localName))) {
    throw const FormatException(wordLayoutMessage);
  }

  final glyphs = TtfParser(font).charToGlyphIndexMap;
  for (final t in body.descendantElements.where((e) => e.localName == 't')) {
    if (t.innerText.runes.any((r) => r > 32 && !glyphs.containsKey(r))) {
      throw const FormatException(
        'For this writing system, export a PDF from Word.',
      );
    }
  }
  XmlElement? relationships;
  final images = <String, pw.MemoryImage>{};
  int pixelCount = 0;
  pw.Widget picture(XmlElement drawing) {
    final blip = drawing.descendantElements
        .where((e) => e.localName == 'blip')
        .singleOrNull;
    final id = blip?.attributes
        .where((a) => a.localName == 'embed')
        .singleOrNull
        ?.value;
    relationships ??= readXml('word/_rels/document.xml.rels');
    final rel = relationships!.childElements
        .where((e) => e.getAttribute('Id') == id)
        .singleOrNull;
    final target = rel?.getAttribute('Target') ?? '';
    if (id == null ||
        rel?.getAttribute('TargetMode') == 'External' ||
        !RegExp(
          r'^media/[\w.-]+\.(png|jpe?g)$',
          caseSensitive: false,
        ).hasMatch(target)) {
      throw const FormatException(wordLayoutMessage);
    }
    final image = images.putIfAbsent(target, () {
      final bytes = readPart('word/$target', 6 * 1024 * 1024);
      if (bytes.length < 24 ||
          !(bytes[0] == 0xff && bytes[1] == 0xd8 ||
              ByteData.sublistView(bytes).getUint32(0) == 0x89504e47)) {
        throw const FormatException(wordLayoutMessage);
      }
      final image = pw.MemoryImage(bytes);
      pixelCount += image.width! * image.height!;
      if (pixelCount > 16000000) throw const FormatException(wordLayoutMessage);
      return image;
    });
    final extent = drawing.descendantElements
        .where((e) => e.localName == 'extent')
        .firstOrNull;
    final width = double.tryParse(extent?.getAttribute('cx') ?? '');
    return pw.Image(
      image,
      width: ((width ?? image.width! * 12700) / 12700).clamp(1, 480).toDouble(),
      height: null,
      fit: pw.BoxFit.contain,
    );
  }

  String paragraph(XmlElement p) => p.descendantElements
      .map(
        (e) => switch (e.localName) {
          't' => e.innerText,
          'tab' => '    ',
          'br' || 'cr' => '\n',
          _ => '',
        },
      )
      .join();
  final blocks = <pw.Widget>[];
  for (final block in body.childElements) {
    if (block.localName == 'p') {
      final line = StringBuffer();
      void flush() {
        if (line.isEmpty) return;
        blocks.add(pw.Text(line.toString(), overflow: pw.TextOverflow.span));
        line.clear();
      }

      for (final e in block.descendantElements) {
        switch (e.localName) {
          case 't':
            line.write(e.innerText);
          case 'tab':
            line.write('    ');
          case 'cr':
            line.writeln();
          case 'br':
            if (e.attributes.any(
              (a) => a.localName == 'type' && a.value == 'page',
            )) {
              flush();
              blocks.add(pw.NewPage());
            } else {
              line.writeln();
            }
          case 'drawing':
            flush();
            blocks.add(
              pw.ConstrainedBox(
                constraints: const pw.BoxConstraints(maxHeight: 620),
                child: picture(e),
              ),
            );
        }
      }
      flush();
      blocks.add(pw.SizedBox(height: 6));
    } else if (block.localName == 'tbl') {
      final rows = <List<String>>[];
      for (final tr in block.childElements.where((e) => e.localName == 'tr')) {
        final cells = tr.childElements
            .where((e) => e.localName == 'tc')
            .map(
              (cell) => cell.childElements
                  .where((e) => e.localName == 'p')
                  .map(paragraph)
                  .join('\n'),
            )
            .toList();
        if (cells.isEmpty ||
            cells.length > 10 ||
            cells.any((v) => v.length > 1800)) {
          throw const FormatException(wordLayoutMessage);
        }
        rows.add(cells);
      }
      if (rows.isEmpty ||
          rows.any((r) => r.length != rows.first.length) ||
          block.descendantElements.any(
            (e) =>
                {'gridSpan', 'vMerge', 'tbl', 'drawing'}.contains(e.localName),
          )) {
        throw const FormatException(wordLayoutMessage);
      }
      blocks.add(pw.TableHelper.fromTextArray(data: rows, headerCount: 0));
    } else if (block.localName != 'sectPr') {
      throw const FormatException(wordLayoutMessage);
    }
  }
  if (blocks.isEmpty || blocks.length > 3000) {
    throw const FormatException(wordLayoutMessage);
  }
  final pdf = pw.Document(
    theme: pw.ThemeData.withFont(base: pw.Font.ttf(font)),
  );
  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      maxPages: 150,
      // MultiPage's own maxPages only checks repeated layouts in debug builds.
      header: (context) {
        if (context.pageNumber > 150) {
          throw const FormatException(
            'Word document exceeds 150 pages. Split it before printing.',
          );
        }
        return pw.SizedBox();
      },
      build: (_) => blocks,
    ),
  );
  return pdf.save();
}
