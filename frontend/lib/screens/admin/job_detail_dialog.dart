import '../../widgets/admin/admin_badge.dart';
import '../../widgets/admin/admin_primitives.dart';

import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../widgets/admin/admin_spinner.dart';
import '../../services/admin_api_service.dart';

class JobDetailDialog extends StatefulWidget {
  final String jobId;
  final Map<String, dynamic>? initialData;

  const JobDetailDialog({super.key, required this.jobId, this.initialData});

  @override
  State<JobDetailDialog> createState() => _JobDetailDialogState();
}

class _JobDetailDialogState extends State<JobDetailDialog> {
  bool _isLoading = false;
  bool _isRetrying = false;
  String? _errorMessage;
  Map<String, dynamic>? _job;

  bool _canRetryJob() {
    final status = (_job?['status'] ?? '').toString().toUpperCase();
    return status == 'FAILED' ||
        status == 'FINAL_FAILED' ||
        status == 'CANCELLED';
  }

  Future<void> _handleRetryJob() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AdminDialog(
        title: const Text('Retry Print Job?'),
        content: Text(
          'Retry print job ${widget.jobId} with a new release code?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Confirm Retry'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isRetrying = true);
    try {
      final res = await AdminApiService.retryPrintJob(widget.jobId);
      if (!mounted) return;
      setState(() {
        _isRetrying = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        AdminToast(
          width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
          content: Text(
            'Job #${widget.jobId} re-queued! New release code: ${res['release_code'] ?? 'Active'}',
          ),
          backgroundColor: AppTheme.success,
        ),
      );
      _loadJob();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isRetrying = false);
      ScaffoldMessenger.of(context).showSnackBar(
        AdminToast(
          width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppTheme.danger,
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _job = widget.initialData;
    const detailFields = [
      'amount',
      'total_sheets',
      'is_duplex',
      'retry_count',
      'cups_printer_name',
      'user_roll_number',
      'error_code',
      'mime_type',
    ];
    if (_job == null || detailFields.any((key) => !_job!.containsKey(key))) {
      _loadJob();
    }
  }

  Future<void> _loadJob() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final data = await AdminApiService.getPrintJobDetail(widget.jobId);
      if (mounted) {
        setState(() {
          _job = data;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Widget _buildStatusChip(String status) => AdminBadge(
    adminStatusLabel(status),
    tone: switch (status.toUpperCase()) {
      'COMPLETED' => AdminTone.success,
      'FAILED' || 'FINAL_FAILED' => AdminTone.danger,
      'CANCELLED' => AdminTone.warning,
      'PRINTING' => AdminTone.blue,
      _ => AdminTone.neutral,
    },
  );

  Widget _buildInfoRow(
    String label,
    String value, {
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final caption = Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        );
        final content = Text(
          value,
          style: const TextStyle(
            fontSize: 13,
            height: 1.4,
            fontWeight: FontWeight.w500,
          ),
        );
        if (constraints.maxWidth < 440) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              caption,
              const SizedBox(height: 6),
              content,
              if (trailing != null) ...[const SizedBox(height: 6), trailing],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 2, child: caption),
            const SizedBox(width: 16),
            Expanded(flex: 3, child: content),
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
          ],
        );
      },
    ),
  );

  Widget _buildSectionCard(
    String title,
    IconData icon,
    List<Widget> children,
  ) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(),
          ),
          ...children,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const AdminDialog(
        title: Text('Print job'),
        content: Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: AdminSpinner()),
        ),
      );
    }
    if (_errorMessage != null) {
      return AdminDialog(
        title: const Text('Print job'),
        content: AdminAlert(child: Text(_errorMessage!)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton(onPressed: _loadJob, child: const Text('Retry')),
        ],
      );
    }
    return AdminDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _job?['document_name'] ?? 'Print job',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Job ${_job?['id'] ?? widget.jobId}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              _buildStatusChip(_job?['status'] ?? 'QUEUED'),
            ],
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Error Alert (if failed)
            if ((_job?['status'] == 'FAILED' ||
                    _job?['status'] == 'FINAL_FAILED' ||
                    _job?['status'] == 'CANCELLED') &&
                (_job?['error_message'] != null ||
                    _job?['error_code'] != null)) ...[
              AdminAlert(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _job?['error_code'] ?? 'Print error',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _job?['error_message'] ??
                          'Unable to complete this print job.',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            // Section 1: Print & Document Specifications
            _buildSectionCard('Document', Icons.description_outlined, [
              _buildInfoRow('Document Name', _job?['document_name'] ?? '-'),
              _buildInfoRow('Order ID', _job?['order_id'] ?? '-'),
              _buildInfoRow('Total Pages', '${_job?['pages'] ?? 1} pages'),
              _buildInfoRow('Copies', '${_job?['copies'] ?? 1}x copies'),
              _buildInfoRow(
                'Sheets Dispatched',
                '${_job?['total_sheets'] ?? 1} sheets',
              ),
              _buildInfoRow(
                'Color Mode',
                _job?['is_color'] == true ? 'Full Color' : 'Monochrome (B&W)',
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _job?['is_color'] == true
                        ? const Color(0xFFFAF5FF)
                        : AppTheme.surfaceSubtle,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _job?['is_color'] == true ? 'COLOR' : 'B&W',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: _job?['is_color'] == true
                          ? const Color(0xFF7E22CE)
                          : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
              _buildInfoRow(
                'Duplexing',
                _job?['is_duplex'] == true
                    ? '2-Sided (Duplex)'
                    : '1-Sided (Simplex)',
              ),
              if (_job?['mime_type'] != null)
                _buildInfoRow('MIME Type', _job?['mime_type']),
            ]),
            const SizedBox(height: 16),

            // Section 2: User Identity & Department
            _buildSectionCard(
              'User & Department Details',
              Icons.person_outline_rounded,
              [
                _buildInfoRow('User Name', _job?['user_name'] ?? 'Customer'),
                _buildInfoRow('Email Address', _job?['user_email'] ?? '-'),
                _buildInfoRow(
                  'Roll / Student ID',
                  _job?['user_roll_number'] ?? '-',
                ),
                _buildInfoRow(
                  'Department',
                  _job?['department_name'] ?? 'General',
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.primarySurface,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _job?['department_name'] ?? 'General',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryDark,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Section 3: Hardware & CUPS Station
            _buildSectionCard(
              'Printer & station',
              Icons.local_printshop_outlined,
              [
                _buildInfoRow(
                  'Printer Station',
                  _job?['printer_name'] ?? 'Local Station',
                ),
                _buildInfoRow(
                  'CUPS Queue',
                  _job?['cups_printer_name'] ?? 'Default',
                ),
                if (_job?['cups_job_id'] != null)
                  _buildInfoRow('CUPS Job ID', '${_job?['cups_job_id']}'),
                _buildInfoRow(
                  'Retry Attempts',
                  '${_job?['retry_count'] ?? 0} retries',
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Section 4: Billing & Audit Timestamps
            _buildSectionCard(
              'Financials & Lifecycle Timestamps',
              Icons.receipt_long_outlined,
              [
                _buildInfoRow(
                  'Billed Amount',
                  '₹${_job?['amount'] ?? 0} ${_job?['currency'] ?? 'INR'}',
                ),
                _buildInfoRow('Submitted At', _job?['created_at'] ?? '-'),
                _buildInfoRow(
                  _job?['status'] == 'CANCELLED'
                      ? 'Cancelled At'
                      : (_job?['status'] == 'FAILED' ||
                                _job?['status'] == 'FINAL_FAILED'
                            ? 'Failed At'
                            : 'Completed / Finished At'),
                  _job?['completed_at'] ??
                      ((_job?['status'] == 'COMPLETED' ||
                              _job?['status'] == 'CANCELLED' ||
                              _job?['status'] == 'FAILED' ||
                              _job?['status'] == 'FINAL_FAILED')
                          ? '-'
                          : 'Pending / In Progress'),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        if (_canRetryJob()) ...[
          OutlinedButton.icon(
            onPressed: _isRetrying ? null : _handleRetryJob,
            icon: _isRetrying
                ? const SizedBox(width: 16, height: 16, child: AdminSpinner())
                : const Icon(Icons.replay_rounded, size: 18),
            label: Text(_isRetrying ? 'Retrying...' : 'Retry Print Job'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.primary,
              side: const BorderSide(color: AppTheme.primary),
            ),
          ),
        ],
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close Details'),
        ),
      ],
    );
  }
}
