import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/document.dart';
import '../models/order.dart';
import '../services/api_error.dart';
import '../services/invoice_service.dart';
import '../utils/download_helper.dart';

class InvoicePreviewDialog extends StatefulWidget {
  final PrintOrder order;
  final List<DocumentPrintConfig>? configs;
  final List<UploadedDocument>? documents;
  final String? paymentId;
  final String? otp;
  final String? userName;
  final String? userRoll;
  final String? userEmail;
  final String? userDept;
  final String? location;

  const InvoicePreviewDialog({
    super.key,
    required this.order,
    this.configs,
    this.documents,
    this.paymentId,
    this.otp,
    this.userName,
    this.userRoll,
    this.userEmail,
    this.userDept,
    this.location,
  });

  static Future<void> show(
    BuildContext context, {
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
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => InvoicePreviewDialog(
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
      ),
    );
  }

  @override
  State<InvoicePreviewDialog> createState() => _InvoicePreviewDialogState();
}

class _InvoicePreviewDialogState extends State<InvoicePreviewDialog> {
  bool _isDownloading = false;

  Future<void> _handleDownload() async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      await InvoiceService.generateAndDownloadInvoice(
        order: widget.order,
        configs: widget.configs,
        documents: widget.documents,
        paymentId: widget.paymentId,
        otp: widget.otp,
        userName: widget.userName,
        userRoll: widget.userRoll,
        userEmail: widget.userEmail,
        userDept: widget.userDept,
        location: widget.location,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invoice saved.'),
            backgroundColor: Color(0xFF16A34A),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on DownloadCancelled {
      // The system save dialog was cancelled.
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userError(e, fallback: 'Invoice could not be saved. Try again.')),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  Future<void> _handleOpenPdf() async {
    try {
      final bytes = await InvoiceService.generateInvoicePdfBytes(
        order: widget.order,
        configs: widget.configs,
        documents: widget.documents,
        paymentId: widget.paymentId,
        otp: widget.otp,
        userName: widget.userName,
        userRoll: widget.userRoll,
        userEmail: widget.userEmail,
        userDept: widget.userDept,
        location: widget.location,
      );
      openPdfInNewTab(bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userError(e, fallback: 'Invoice could not be opened. Try again.')),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final details = InvoiceService.receiptDetails(
      order,
      paymentId: widget.paymentId,
      otp: widget.otp,
      userName: widget.userName,
      userRoll: widget.userRoll,
      userEmail: widget.userEmail,
      userDept: widget.userDept,
      location: widget.location,
    );
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600, maxHeight: 820),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 6, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Printing receipt',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Image.asset(
                      InvoiceService.receiptBanner,
                      height: 76,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 16),
                    for (final entry in details.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 105,
                              child: Text(
                                entry.key,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            Expanded(child: SelectableText(entry.value)),
                          ],
                        ),
                      ),
                    const Divider(height: 28),
                    for (final row in order.invoiceRows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    row[1],
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(row[8]),
                              ],
                            ),
                            if (row[0].isNotEmpty)
                              Text(
                                '${InvoiceService.itemOptions(row)}\nQty: ${row[6]}   /   Rate: ${row[7]}',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    const Divider(),
                    Row(
                      children: [
                        const Expanded(child: Text('Total')),
                        Text(
                          '${order.currency} ${order.amount.toStringAsFixed(2)}',
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                children: [
                  if (kIsWeb)
                    OutlinedButton(
                      onPressed: _handleOpenPdf,
                      child: const Text('Open PDF'),
                    ),
                  FilledButton.icon(
                    onPressed: _isDownloading ? null : _handleDownload,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(_isDownloading ? 'Saving...' : 'Save PDF'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
