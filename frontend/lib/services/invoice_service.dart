import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/document.dart';
import '../models/order.dart';
import '../services/customer_auth_service.dart';
import '../utils/download_helper.dart';

class InvoiceService {
  static String formatInvoiceDateTime(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return 'Not recorded';
    }
    final s = raw.trim();
    DateTime? dt;
    try {
      final iso = s.replaceAll(' ', 'T');
      if (iso.endsWith('Z') ||
          iso.contains('+') ||
          (iso.contains('-') && iso.lastIndexOf('-') > 10)) {
        dt = DateTime.tryParse(iso)?.toLocal();
      } else {
        dt =
            DateTime.tryParse('${iso}Z')?.toLocal() ??
            DateTime.tryParse(iso)?.toLocal();
      }
    } catch (_) {}
    if (dt == null) return 'Not recorded';
    return DateFormat('dd MMM yyyy, hh:mm a').format(dt);
  }

  static Future<Uint8List> generateInvoicePdfBytes({
    required PrintOrder order,
    List<DocumentPrintConfig>? configs,
    List<UploadedDocument>? documents,
    String? paymentId,
    String? otp,
    String? userName,
    String? userRoll,
    String? userEmail,
    String? userDept,
    String? location,
  }) async {
    final banner = pw.MemoryImage(
      (await rootBundle.load(receiptBanner)).buffer.asUint8List(),
    );
    final normal = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Manrope-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Manrope-Bold.ttf'),
    );
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: normal, bold: bold),
    );
    final details = receiptDetails(
      order,
      paymentId: paymentId,
      otp: otp,
      userName: userName,
      userRoll: userRoll,
      userEmail: userEmail,
      userDept: userDept,
      location: location,
    );
    final blue = PdfColor.fromHex('#183E78');
    pw.Widget cell(
      String value, {
      bool numeric = false,
      bool heading = false,
    }) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      child: pw.Text(
        value,
        textAlign: numeric ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: heading ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(38),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'Achuppori   /   ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8),
          ),
        ),
        build: (_) => [
          pw.Center(
            child: pw.Image(
              banner,
              width: 390,
              height: 78,
              fit: pw.BoxFit.contain,
            ),
          ),
          pw.Divider(color: blue),
          pw.SizedBox(height: 12),
          pw.Text(
            'Printing receipt',
            style: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              fontSize: 19,
              color: blue,
            ),
          ),
          pw.SizedBox(height: 8),
          for (final entry in details.entries)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.SizedBox(
                    width: 105,
                    child: pw.Text(
                      entry.key,
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                  ),
                  pw.Expanded(
                    child: pw.Text(
                      entry.value,
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                  ),
                ],
              ),
            ),
          pw.SizedBox(height: 12),
          pw.Table(
            columnWidths: {
              0: const pw.FlexColumnWidth(3),
              1: const pw.FlexColumnWidth(.55),
              2: const pw.FlexColumnWidth(1),
              3: const pw.FlexColumnWidth(1),
            },
            border: pw.TableBorder(
              horizontalInside: pw.BorderSide(
                color: PdfColors.grey300,
                width: .5,
              ),
            ),
            children: [
              pw.TableRow(
                repeat: true,
                decoration: const pw.BoxDecoration(color: PdfColors.blueGrey50),
                children: [
                  cell('Document', heading: true),
                  for (final t in ['Qty', 'Rate', 'Amount'])
                    cell(t, heading: true, numeric: true),
                ],
              ),
              for (final row in order.invoiceRows)
                pw.TableRow(
                  children: [
                    cell(
                      [
                        row[1],
                        itemOptions(row),
                      ].where((v) => v.isNotEmpty).join('\n'),
                    ),
                    cell(row[6], numeric: true),
                    cell(row[7], numeric: true),
                    cell(row[8], numeric: true),
                  ],
                ),
            ],
          ),
          pw.Divider(color: blue),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Total   ${order.currency} ${order.amount.toStringAsFixed(2)}',
              style: pw.TextStyle(
                color: blue,
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  // Official NEC letterhead also used by the Fee Portal: nec.edu.in/wp-content/uploads/2025/04/Mobile-logo-new-Apr12.png
  static const receiptBanner = 'assets/images/nec-official-receipt-banner.png';

  static String itemOptions(List<String> row) => row[0].isEmpty
      ? ''
      : 'Pages: ${row[2]}  /  ${row[3]}  /  ${row[4]}  /  Copies: ${row[5]}';

  static Map<String, String> receiptDetails(
    PrintOrder order, {
    String? paymentId,
    String? otp,
    String? userName,
    String? userRoll,
    String? userEmail,
    String? userDept,
    String? location,
  }) {
    final signedIn = CustomerAuthService().currentUser;
    final customer = signedIn?.id.toString() == order.userId ? signedIn : null;
    return {
      'Order': order.id,
      'Order status': order.statusLabel,
      'Order date': formatInvoiceDateTime(order.createdAt),
      'Payment reference': paymentId ?? '',
      'Category': order.receiptCategory,
      'Name': userName ?? customer?.fullName ?? '',
      'Roll number': userRoll ?? order.rollNumber ?? customer?.rollNumber ?? '',
      'Email': userEmail ?? customer?.email ?? '',
      'Department': userDept ?? order.department ?? customer?.department ?? '',
      'Location': location ?? '',
      'Pages': '${order.totalPages}',
      'Pickup code': order.isWaitingOtp ? otp ?? '' : '',
    }..removeWhere((key, value) => value.trim().isEmpty);
  }

  static Future<void> generateAndDownloadInvoice({
    required PrintOrder order,
    List<DocumentPrintConfig>? configs,
    List<UploadedDocument>? documents,
    String? paymentId,
    String? otp,
    String? userName,
    String? userRoll,
    String? userEmail,
    String? userDept,
    String? location,
  }) async {
    final bytes = await generateInvoicePdfBytes(
      order: order,
      configs: configs,
      documents: documents,
      paymentId: paymentId,
      otp: otp,
      userName: userName,
      userRoll: userRoll,
      userEmail: userEmail,
      userDept: userDept,
      location: location,
    );

    final safeId = order.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final filename = 'Invoice_$safeId.pdf';
    await downloadFile(bytes, filename);
  }
}
