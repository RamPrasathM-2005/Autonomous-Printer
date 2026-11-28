class PrintLineItem {
  final String filename;
  final int pages;
  final int copies;
  final bool colour;
  final String amount;
  final String sourceCategory;
  const PrintLineItem({
    required this.filename,
    required this.pages,
    required this.copies,
    required this.colour,
    required this.amount,
    this.sourceCategory = "upload",
  });
  factory PrintLineItem.fromJson(Map<String, dynamic> json) => PrintLineItem(
    sourceCategory: json['source_category'] ?? "upload",
    filename: json['filename'] as String? ?? 'Document',
    pages: (json['pages'] as num?)?.toInt() ?? 0,
    copies: (json['copies'] as num?)?.toInt() ?? 1,
    colour: json['colour'] == true,
    amount: num.tryParse('${json['amount']}')?.toStringAsFixed(2) ?? '',
  );
}

class PrintSettings {
  final double baseFee;
  final bool hasPricingSnapshot;
  final String pageRange;
  final int copies;
  final bool colour;
  final String sides; // one-sided, two-sided-long-edge, two-sided-short-edge
  final String paperSize; // A4, Letter, Legal
  final String orientation; // portrait, landscape
  final bool mockPrinting;
  final List<PrintLineItem> items;
  final String? cupsPrinterName;
  final String? printerName;
  final bool printerSelectionLocked;
  final String? documentFilename;
  final String sourceCategory;

  PrintSettings({
    this.baseFee = 0,
    this.hasPricingSnapshot = false,
    this.pageRange = 'all',
    this.copies = 1,
    this.colour = false,
    this.sides = 'one-sided',
    this.paperSize = 'A4',
    this.orientation = 'portrait',
    this.mockPrinting = false,
    this.items = const [],
    this.cupsPrinterName,
    this.printerName,
    this.printerSelectionLocked = false,
    this.documentFilename,
    this.sourceCategory = "upload",
  });

  Map<String, dynamic> toJson() => {
    'pageRange': pageRange,
    'copies': copies,
    'colour': colour,
    'sides': sides,
    'paperSize': paperSize,
    'orientation': orientation,
    if (cupsPrinterName != null) 'cups_printer_name': cupsPrinterName,
    if (printerName != null) 'printer_name': printerName,
    'printer_selection_locked': printerSelectionLocked,
  };

  factory PrintSettings.fromJson(Map<String, dynamic> json) {
    return PrintSettings(
      baseFee: (json['base_fee'] as num?)?.toDouble() ?? 0,
      hasPricingSnapshot: json['base_fee'] is num,
      pageRange: json['pageRange'] ?? json['page_range'] ?? 'all',
      copies: json['copies'] ?? 1,
      colour: json['colour'] ?? false,
      sides: json['sides'] ?? 'one-sided',
      paperSize: json['paperSize'] ?? json['paper_size'] ?? 'A4',
      orientation: json['orientation'] ?? 'portrait',
      mockPrinting: json['mockPrinting'] == true,
      documentFilename: json['document_filename'],
      sourceCategory: json['source_category'] ?? "upload",
      cupsPrinterName: json['cups_printer_name'],
      printerName: json['printer_name'],
      printerSelectionLocked: json['printer_selection_locked'] == true,
      items: (json['items'] as List? ?? const [])
          .map(
            (item) =>
                PrintLineItem.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList(),
    );
  }
}

class PrintOrder {
  final String id;
  final String? userId;
  final String? rollNumber;
  final String? department;
  final String documentId;
  final String printServerId;
  final PrintSettings printSettings;
  final int totalPages;
  final int copies;
  final double amount;
  final String currency;
  final String status;
  final String? releaseCode;
  final String createdAt;
  final String? errorCode;
  final String? errorMessage;

  PrintOrder({
    required this.id,
    this.userId,
    this.errorCode,
    this.errorMessage,
    this.rollNumber,
    this.department,
    required this.documentId,
    required this.printServerId,
    required this.printSettings,
    required this.totalPages,
    required this.copies,
    required this.amount,
    required this.currency,
    required this.status,
    this.releaseCode,
    required this.createdAt,
  });

  List<PrintLineItem> get receiptItems => printSettings.items.isNotEmpty
      ? printSettings.items
      : [
          PrintLineItem(
            filename: printSettings.documentFilename ?? 'Document',
            pages: totalPages,
            copies: copies,
            colour: isColor,
            amount: (amount - printSettings.baseFee).toStringAsFixed(2),
            sourceCategory: printSettings.sourceCategory,
          ),
        ];

  List<List<String>> get invoiceRows {
    final rows = <List<String>>[];
    for (final item in receiptItems) {
      final quantity = item.pages * item.copies;
      final subtotal = double.tryParse(item.amount);
      rows.add([
        '${rows.length + 1}',
        item.filename,
        pageRange,
        item.colour ? 'Full Color' : 'Black & White',
        duplex ? 'Double-Sided' : 'Single-Sided',
        '${item.copies}',
        '$quantity',
        subtotal != null &&
                quantity > 0 &&
                (printSettings.items.isNotEmpty ||
                    printSettings.hasPricingSnapshot)
            ? 'Rs ${(subtotal / quantity).toStringAsFixed(2)}'
            : 'Not recorded',
        subtotal == null ? 'Not recorded' : 'Rs ${subtotal.toStringAsFixed(2)}',
      ]);
    }
    final itemsTotal = receiptItems.fold<double>(
      0,
      (sum, item) => sum + (double.tryParse(item.amount) ?? 0),
    );
    final fee = printSettings.items.isNotEmpty
        ? amount - itemsTotal
        : printSettings.baseFee;
    if (fee > 0.005) {
      rows.add([
        '',
        'Service fee',
        '',
        '',
        '',
        '',
        '',
        '',
        'Rs ${fee.toStringAsFixed(2)}',
      ]);
    }
    return rows;
  }

  String get formattedAmount => '₹${amount.toStringAsFixed(2)}';

  bool get isWaitingOtp => status.toUpperCase() == 'WAITING_FOR_OTP';
  String get statusLabel => switch (status.toUpperCase()) {
    'CREATED' || 'WAITING_FOR_PAYMENT' => 'Awaiting payment',
    'PAID' => 'Paid',
    'JOB_QUEUED' => 'Queued',
    'WAITING_FOR_OTP' => 'Ready to release',
    'RELEASED' => 'Queued for printing',
    'PRINTING' => 'Printing',
    'COMPLETED' => 'Completed',
    'FAILED' => 'Needs attention',
    'EXPIRED' => 'Expired',
    'REFUNDED' => 'Refunded',
    'CANCELLED' => 'Cancelled',
    _ => 'Status unavailable',
  };
  bool get isCompleted => status.toUpperCase() == 'COMPLETED';
  bool get isPrinting => status.toUpperCase() == 'PRINTING';
  bool get isPendingPayment =>
      const {'CREATED', 'WAITING_FOR_PAYMENT'}.contains(status.toUpperCase());
  bool get isPending => const {
    'CREATED',
    'WAITING_FOR_PAYMENT',
    'PAID',
    'JOB_QUEUED',
    'WAITING_FOR_OTP',
    'RELEASED',
    'PRINTING',
  }.contains(status.toUpperCase());

  bool get isColor => printSettings.colour;
  bool get duplex => printSettings.sides != 'one-sided';
  String get paperSize => printSettings.paperSize;
  String get receiptCategory {
    final sources = printSettings.items.isNotEmpty
        ? printSettings.items.map((item) => item.sourceCategory).toSet()
        : {printSettings.sourceCategory};
    return sources
        .map(
          (source) => switch (source) {
            'scan' => 'Scan & Print',
            'upload' => 'Upload & Print',
            _ => 'Not recorded',
          },
        )
        .join(' / ');
  }

  String get pageRange => printSettings.pageRange;

  factory PrintOrder.fromJson(Map<String, dynamic> json) {
    return PrintOrder(
      id: json['id'] ?? '',
      errorCode: json['errorCode'] ?? json['error_code'],
      errorMessage: json['errorMessage'] ?? json['error_message'],
      userId: (json['userId'] ?? json['user_id'])?.toString(),
      rollNumber: json['rollNumber'] ?? json['roll_number'],
      department: json['department'],
      documentId: json['documentId'] ?? json['document_id'] ?? '',
      printServerId: json['printServerId'] ?? json['print_server_id'] ?? '',
      printSettings: (json['printSettings'] ?? json['print_settings']) != null
          ? PrintSettings.fromJson(
              (json['printSettings'] ?? json['print_settings'])
                  as Map<String, dynamic>,
            )
          : PrintSettings(),
      totalPages: json['totalPages'] ?? json['total_pages'] ?? 1,
      copies: json['copies'] ?? 1,
      amount: (json['amount'] is num)
          ? (json['amount'] as num).toDouble()
          : 0.0,
      currency: json['currency'] ?? 'INR',
      status: json['status'] ?? 'WAITING_FOR_PAYMENT',
      releaseCode: json['releaseCode'] ?? json['release_code'],
      createdAt: json['createdAt'] ?? json['created_at'] ?? '',
    );
  }
}

class OrderOtp {
  final String orderId;
  final String otp;
  final DateTime? expiresAt;
  final Map<String, dynamic>? printerOtps;
  final String? selectedPrinter;
  final bool printerSelectionLocked;

  OrderOtp({
    required this.orderId,
    required this.otp,
    this.expiresAt,
    this.printerOtps,
    this.selectedPrinter,
    this.printerSelectionLocked = false,
  });

  String get otpCode {
    if (selectedPrinter != null && printerOtps != null) {
      final pInfo = printerOtps![selectedPrinter];
      if (pInfo is Map && pInfo['otp'] != null) {
        return pInfo['otp'].toString();
      }
      final isUnit2 =
          selectedPrinter!.contains('E9A0F4') ||
          selectedPrinter!.contains('Unit 2') ||
          selectedPrinter!.contains('Printer_2');
      if (isUnit2) {
        final p2 =
            printerOtps!['HP_LaserJet_400_M401dn_E9A0F4'] ??
            printerOtps!['Printer_2'];
        if (p2 is Map && p2['otp'] != null) {
          return p2['otp'].toString();
        }
      } else {
        final p1 = printerOtps!['HP_LaserJet_400_M401dn_F36EC0'];
        if (p1 is Map && p1['otp'] != null) {
          return p1['otp'].toString();
        }
      }
    }
    return otp;
  }

  factory OrderOtp.fromJson(Map<String, dynamic> json) {
    return OrderOtp(
      orderId: json['orderId'] ?? json['order_id'] ?? '',
      otp: json['otp'] ?? '',
      expiresAt: DateTime.tryParse(
        (json['expiresAt'] ?? json['expires_at'] ?? '').toString(),
      ),
      printerOtps: json['printerOtps'] ?? json['printer_otps'],
      selectedPrinter: json['selectedPrinter'] ?? json['selected_printer'],
      printerSelectionLocked:
          json['printerSelectionLocked'] == true ||
          json['printer_selection_locked'] == true,
    );
  }
}
