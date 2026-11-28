import 'pricing.dart';

class UploadedDocument {
  final String documentId;
  final String originalFilename;
  final int pages;
  final int size;
  final String status;
  String sourceCategory = "upload";

  UploadedDocument({
    required this.documentId,
    required this.originalFilename,
    required this.pages,
    required this.size,
    required this.status,
  });

  String get id => documentId;
  String get filename => originalFilename;
  bool get isPdf => originalFilename.toLowerCase().endsWith('.pdf');

  String get formattedSize {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  factory UploadedDocument.fromJson(Map<String, dynamic> json) {
    return UploadedDocument(
      documentId: json['documentId'] ?? json['id'] ?? '',
      originalFilename:
          json['originalFilename'] ?? json['original_filename'] ?? 'file',
      pages: json['pages'] ?? json['page_count'] ?? 1,
      size: json['size'] ?? json['file_size'] ?? 0,
      status: json['status'] ?? 'UPLOADED',
    );
  }
}

class DocumentPrintConfig {
  final UploadedDocument document;
  int copies;
  bool isColor;
  String sides; // 'one-sided', 'two-sided-long-edge', 'two-sided-short-edge'
  String paperSize; // 'A4', 'Letter', 'Legal'
  String printQuality; // 'Standard', 'High (600 DPI)', 'Draft'
  String rangeOption; // 'all', 'odd', 'even', 'custom'
  String customRange;
  String orientation; // 'portrait', 'landscape'
  bool hasCustomSettings;
  bool hasCustomCopies;
  PrintPricing? pricing;

  DocumentPrintConfig({
    required this.document,
    this.copies = 1,
    this.isColor = false,
    this.sides = 'one-sided',
    this.paperSize = 'A4',
    this.printQuality = 'Standard',
    this.rangeOption = 'all',
    this.customRange = '',
    this.orientation = 'portrait',
    this.hasCustomSettings = false,
    this.hasCustomCopies = false,
    this.pricing,
  });

  bool get isCustomRange => rangeOption == 'custom';

  String get colorDescription => isColor ? 'Full Color' : 'Black & White';
  String get sidesDescription =>
      sides == 'one-sided' ? 'Single-Sided' : 'Double-Sided';
  String get pageRangeDescription =>
      (isCustomRange && customRange.trim().isNotEmpty)
      ? customRange.trim()
      : (rangeOption == 'all'
            ? 'All Pages'
            : (rangeOption == 'odd' ? 'Odd Pages' : 'Even Pages'));

  List<int> get previewPages {
    final total = document.pages <= 0 ? 1 : document.pages;
    final all = List<int>.generate(total, (index) => index + 1);
    if (rangeOption == 'odd') return all.where((page) => page.isOdd).toList();
    if (rangeOption == 'even') return all.where((page) => page.isEven).toList();
    if (!isCustomRange) return all;
    if (customRange.trim().isEmpty) return [];
    final selected = <int>{};
    for (final part in customRange.split(',')) {
      final bounds = part.trim().split('-');
      final first = int.tryParse(bounds.first.trim());
      final last = int.tryParse(bounds.last.trim());
      if (bounds.length > 2 ||
          first == null ||
          last == null ||
          first < 1 ||
          last > total ||
          first > last) {
        return [];
      }
      for (var page = first; page <= last; page++) {
        selected.add(page);
      }
    }
    return selected.toList()..sort();
  }

  int get calculatedPages => previewPages.length;

  double get estimatedCost {
    final perPageBase = pricing?.rate(isColor) ?? 0;
    final totalPg = calculatedPages;
    return double.parse((totalPg * copies * perPageBase).toStringAsFixed(2));
  }

  DocumentPrintConfig copyWith({
    UploadedDocument? document,
    int? copies,
    bool? isColor,
    String? sides,
    String? paperSize,
    String? printQuality,
    String? rangeOption,
    String? customRange,
    String? orientation,
    bool? hasCustomSettings,
    bool? hasCustomCopies,
    PrintPricing? pricing,
  }) {
    return DocumentPrintConfig(
      document: document ?? this.document,
      copies: copies ?? this.copies,
      isColor: isColor ?? this.isColor,
      sides: sides ?? this.sides,
      paperSize: paperSize ?? this.paperSize,
      printQuality: printQuality ?? this.printQuality,
      rangeOption: rangeOption ?? this.rangeOption,
      customRange: customRange ?? this.customRange,
      orientation: orientation ?? this.orientation,
      hasCustomSettings: hasCustomSettings ?? this.hasCustomSettings,
      hasCustomCopies: hasCustomCopies ?? this.hasCustomCopies,
      pricing: pricing ?? this.pricing,
    );
  }
}
