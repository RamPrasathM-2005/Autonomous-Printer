import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../config/theme.dart';
import '../../services/admin_api_service.dart';
import '../../services/api_error.dart';
import '../../utils/download_helper.dart';
import '../../widgets/admin/admin_badge.dart';
import '../../widgets/admin/admin_controls.dart';
import '../../widgets/admin/admin_pagination.dart';
import '../../widgets/admin/admin_primitives.dart';
import '../../widgets/admin/admin_spinner.dart';
import '../../widgets/admin/admin_table.dart';
import '../../widgets/admin/admin_toolbar.dart';
import '../../widgets/admin/stat_card.dart';
import '../../widgets/ui_feedback.dart';
import 'admin_shell.dart';

final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹');
final _monthLabel = DateFormat('MMMM yyyy');
final _monthKey = DateFormat('yyyy-MM');

DateTime _ist(DateTime value) =>
    value.toUtc().add(const Duration(hours: 5, minutes: 30));

String _when(Object? value, {bool time = false}) {
  final parsed = DateTime.tryParse(value?.toString() ?? '');
  if (parsed == null) return '-';
  return DateFormat(time ? 'd MMM yyyy, h:mm a' : 'd MMM yyyy')
      .format(_ist(parsed));
}

class ReconciliationScreen extends StatefulWidget {
  const ReconciliationScreen({super.key});

  @override
  State<ReconciliationScreen> createState() => _ReconciliationScreenState();
}

class _ReconciliationScreenState extends State<ReconciliationScreen>
    with SingleTickerProviderStateMixin {
  static const _pageSize = 25;
  static const _states = {
    'BANK_VERIFIED': ('Bank verified', AdminTone.success),
    'SETTLED': ('Settled', AdminTone.blue),
    'AWAITING': ('Awaiting settlement', AdminTone.neutral),
    'ON_HOLD': ('On hold', AdminTone.warning),
  };

  late final TabController _tabs = TabController(length: 3, vsync: this)
    ..addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  late final List<DateTime> _months = () {
    final now = _ist(DateTime.now());
    return [for (var i = 0; i < 24; i++) DateTime(now.year, now.month - i)];
  }();
  late String _month = _monthKey.format(_months.first);

  Map<String, dynamic>? _report;
  List<dynamic> _transactions = [];
  int _transactionTotal = 0;
  int _page = 1;
  String? _state;
  String? _error;
  bool _loading = true;
  String? _busy;
  Timer? _poll;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  bool get _syncing =>
      const ['QUEUED', 'RUNNING'].contains(_report?['sync']?['status']);

  Future<void> _load() async {
    _poll?.cancel();
    final request = ++_request;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        AdminApiService.getReconciliation(_month),
        AdminApiService.getReconciliationTransactions(
          _month,
          state: _state,
          offset: (_page - 1) * _pageSize,
          limit: _pageSize,
        ),
      ]);
      if (!mounted || request != _request) return;
      // Validate both responses before replacing the last complete view.
      final report = results[0];
      final summary = report['summary'];
      if (report['sync'] is! Map ||
          report['issues'] is! List ||
          report['settlements'] is! List ||
          summary is! Map<String, dynamic> ||
          !const ['collected', 'refunded', 'fees', 'bank_verified', 'settled', 'awaiting']
              .every((key) => summary[key] is num)) {
        throw const FormatException('Incomplete reconciliation report');
      }
      final transactions = results[1]['items'] as List;
      final total = results[1]['total'] as int;
      setState(() {
        _report = report;
        _transactions = transactions;
        _transactionTotal = total;
        _error = null;
        _loading = false;
      });
      if (_syncing) _poll = Timer(const Duration(seconds: 4), _load);
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _error = userError(e, fallback: 'Reconciliation could not be loaded.');
        _loading = false;
      });
    }
  }

  void _toast(String message, {Color? color}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      AdminToast(
        width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
        content: Text(message),
        backgroundColor: color,
      ),
    );
  }

  Future<void> _run(String name, Future<void> Function() action) async {
    setState(() => _busy = name);
    try {
      await action();
    } on DownloadCancelled {
      // The administrator closed the save dialog.
    } catch (e) {
      _toast(userError(e), color: AppTheme.danger);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _sync() => _run('sync', () async {
    await AdminApiService.syncSettlements(_month);
    await _load();
  });

  Future<void> _export() => _run('export', () async {
    final bytes = await AdminApiService.exportReconciliation(_month);
    await downloadFile(bytes, 'Achuppori_Reconciliation_$_month.xlsx');
  });

  Future<void> _upload() => _run('upload', () async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'xls', 'txt'],
    );
    if (files.isEmpty) return;
    final result = await AdminApiService.uploadBankStatement(
      await files.first.readAsBytes(),
      files.first.name,
    );
    final verified = result['verified'] as int;
    final different = result['different'] as int;
    final unchanged = result['unchanged'] as int;
    _toast(
      verified + different + unchanged == 0
          ? 'No settlements found in this statement.'
          : [
              '$verified verified',
              if (different > 0) '$different with a different amount',
              if (unchanged > 0) '$unchanged already verified',
            ].join(', '),
      color: different > 0
          ? AppTheme.warning
          : verified + unchanged > 0
          ? AppTheme.success
          : null,
    );
    await _load();
  });

  Future<void> _verify(Map<String, dynamic> settlement) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _BankCreditDialog(settlement: settlement),
    );
    if (saved == true) await _load();
  }

  Future<void> _clear(Map<String, dynamic> settlement) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdminDialog(
        title: const Text('Clear bank match'),
        content: Text(
          '${settlement['id']}\n${_money.format(settlement['amount'])}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _run('clear', () async {
      await AdminApiService.clearBankCredit(settlement['id'] as String);
      await _load();
    });
  }

  Future<void> _review(Map<String, dynamic> issue) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ReviewDialog(issue: issue),
    );
    if (saved == true) await _load();
  }

  void _filter({String? month, String? state, int page = 1}) {
    _month = month ?? _month;
    _state = state;
    _page = page;
    _load();
  }

  @override
  Widget build(BuildContext context) => AdminShell(
    currentSection: AdminNavSection.reconciliation,
    title: 'Reconciliation',
    onRefresh: _load,
    body: _report == null
        ? _error == null
              ? const AdminContentSkeleton(showMetrics: true)
              : _failure()
        : SingleChildScrollView(
            padding: adminPageInsets(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _toolbar(),
                SizedBox(
                  height: 16,
                  child: _loading && !_syncing
                      ? const Align(
                          child: LinearProgressIndicator(minHeight: 2),
                        )
                      : null,
                ),
                if (_error != null || _report!['sync']['error'] != null) ...[
                  AdminAlert(
                    child: Text(_error ?? _report!['sync']['error'] as String),
                  ),
                  const SizedBox(height: 16),
                ],
                _metrics(),
                const SizedBox(height: 20),
                AdminTabs(
                  controller: _tabs,
                  labels: [
                    'Differences (${_report!['summary']['open_issues']})',
                    'Settlements',
                    'Transactions',
                  ],
                ),
                const SizedBox(height: 14),
                switch (_tabs.index) {
                  0 => _issues(),
                  1 => _settlements(),
                  _ => _transactionTable(),
                },
                const SizedBox(height: 32),
              ],
            ),
          ),
  );

  Widget _failure() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppTheme.danger),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _load, child: const Text('Retry')),
      ],
    ),
  );

  Widget _toolbar() {
    Widget icon(String name, IconData value) =>
        _busy == name ? const AdminSpinner(size: 16) : Icon(value, size: 17);
    final synced = _report!['sync']['succeeded_at'];
    return AdminToolbar(
      fields: [
        AdminFilter(
          width: 220,
          child: AdminSelect<String>(
            value: _month,
            decoration: const InputDecoration(labelText: 'Month'),
            items: [
              for (final month in _months)
                DropdownMenuItem(
                  value: _monthKey.format(month),
                  child: Text(_monthLabel.format(month)),
                ),
            ],
            onChanged: (value) {
              if (value != null) _filter(month: value);
            },
          ),
        ),
      ],
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(
            _syncing
                ? 'Syncing with Razorpay'
                : synced == null
                ? 'Not synced'
                : 'Synced ${_when(synced, time: true)}',
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
        ),
        OutlinedButton.icon(
          onPressed: _busy != null || _syncing ? null : _sync,
          icon: _syncing
              ? const AdminSpinner(size: 16)
              : icon('sync', Icons.sync),
          label: const Text('Sync'),
        ),
        OutlinedButton.icon(
          onPressed: _busy != null ? null : _export,
          icon: icon('export', Icons.download_outlined),
          label: const Text('Export'),
        ),
        FilledButton.icon(
          onPressed: _busy != null ? null : _upload,
          icon: icon('upload', Icons.upload_file_outlined),
          label: const Text('Upload bank statement'),
        ),
      ],
    );
  }

  Widget _metrics() {
    final summary = _report!['summary'] as Map<String, dynamic>;
    Widget metric(String title, String key, [String? subtitle]) => StatCard(
      title: title,
      value: _money.format(summary[key]),
      icon: Icons.currency_rupee,
      iconColor: AppTheme.primary,
      subtitle: subtitle,
    );
    return AdminMetrics(
      children: [
        metric(
          'Collected',
          'collected',
          'Refunded ${_money.format(summary['refunded'])}',
        ),
        metric(
          'Bank verified',
          'bank_verified',
          'After fees ${_money.format(summary['fees'])}',
        ),
        metric('Settled, bank not checked', 'settled'),
        metric('Awaiting settlement', 'awaiting'),
      ],
    );
  }

  Widget _panel(List<Widget> children) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppTheme.adminBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _empty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 16),
    child: Text(
      message,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
    ),
  );

  Widget _lines(String primary, String? secondary) => Column(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SelectableText(
        primary,
        maxLines: 1,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      if (secondary != null)
        Text(
          secondary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
    ],
  );

  DataCell _amount(Object? value) => DataCell(
    Text(
      value == null ? '-' : _money.format(value),
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
    ),
  );

  Widget _issues() {
    final issues = (_report!['issues'] as List).cast<Map<String, dynamic>>();
    if (issues.isEmpty) return _panel([_empty('No differences')]);
    return _panel([
      AdminTable(
        compactRows: true,
        table: DataTable(
          columns: const [
            DataColumn(label: Text('Difference')),
            DataColumn(label: Text('Reference')),
            DataColumn(label: Text('Order')),
            DataColumn(label: Text('Amount')),
            DataColumn(label: Text('Date')),
            DataColumn(label: Text('')),
          ],
          rows: [
            for (final issue in issues)
              DataRow(
                cells: [
                  DataCell(
                    _lines(
                      issue['label'] as String,
                      issue['review_note'] as String?,
                    ),
                  ),
                  DataCell(SelectableText(issue['reference'] as String)),
                  DataCell(SelectableText(issue['order_id'] as String? ?? '-')),
                  _amount(issue['amount']),
                  DataCell(Text(_when(issue['at']))),
                  DataCell(
                    issue['review_note'] != null
                        ? const AdminBadge('Reviewed', tone: AdminTone.success)
                        : TextButton(
                            onPressed: () => _review(issue),
                            child: const Text('Review'),
                          ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _bank(Map<String, dynamic> settlement) {
    if (settlement['status'] != 'processed') {
      return settlement['status'] == 'failed'
          ? const AdminBadge('Failed', tone: AdminTone.danger)
          : const AdminBadge('Processing');
    }
    if (settlement['bank_source'] == null) {
      return const AdminBadge('Not checked', tone: AdminTone.warning);
    }
    final verified = settlement['bank_verified'] == true;
    final credited = DateTime.tryParse(settlement['bank_credited_on'] ?? '');
    return Tooltip(
      message: [
        settlement['bank_reference'],
        if (!verified) 'Bank ${_money.format(settlement['bank_amount'])}',
        if (settlement['checked_by'] != null) settlement['checked_by'],
      ].join('\n'),
      child: AdminBadge(
        verified
            ? credited == null
                  ? 'Verified'
                  : 'Verified ${DateFormat('d MMM').format(credited)}'
            : 'Amount differs',
        tone: verified ? AdminTone.success : AdminTone.danger,
      ),
    );
  }

  Widget _settlements() {
    final rows = (_report!['settlements'] as List).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return _panel([_empty('No settlements')]);
    return _panel([
      AdminTable(
        compactRows: true,
        table: DataTable(
          columns: const [
            DataColumn(label: Text('Settlement')),
            DataColumn(label: Text('UTR')),
            DataColumn(label: Text('Total')),
            DataColumn(label: Text('Printing share')),
            DataColumn(label: Text('Bank')),
            DataColumn(label: Text('')),
          ],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [
                  DataCell(_lines(row['id'] as String, _when(row['at']))),
                  DataCell(SelectableText(row['utr'] as String? ?? '-')),
                  _amount(row['amount']),
                  _amount(row['printing_net']),
                  DataCell(_bank(row)),
                  DataCell(
                    row['status'] != 'processed'
                        ? const SizedBox()
                        : AdminRowActions(
                            label: 'Settlement actions',
                            actions: [
                              if (row['bank_verified'] != true)
                                AdminTableAction(
                                  'Enter bank credit',
                                  Icons.account_balance_outlined,
                                  () => _verify(row),
                                ),
                              if (row['bank_source'] != null)
                                AdminTableAction(
                                  'Clear bank match',
                                  Icons.undo,
                                  () => _clear(row),
                                  destructive: true,
                                ),
                            ],
                          ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _transactionTable() {
    final pages = (_transactionTotal / _pageSize).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: 240,
            child: AdminSelect<String?>(
              clearable: true,
              value: _state,
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                const DropdownMenuItem(child: Text('All')),
                for (final entry in _states.entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: Text(entry.value.$1),
                  ),
              ],
              onChanged: (value) => _filter(state: value),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _panel([
          if (_transactions.isEmpty)
            _empty('No transactions')
          else
            AdminTable(
              compactRows: true,
              table: DataTable(
                columns: const [
                  DataColumn(label: Text('Reference')),
                  DataColumn(label: Text('Order')),
                  DataColumn(label: Text('Date')),
                  DataColumn(label: Text('Amount')),
                  DataColumn(label: Text('Fee')),
                  DataColumn(label: Text('Net')),
                  DataColumn(label: Text('Settlement')),
                  DataColumn(label: Text('Status')),
                ],
                rows: [
                  for (final row in _transactions)
                    DataRow(
                      cells: [
                        DataCell(
                          _lines(
                            row['reference'] as String,
                            row['kind'] == 'refund' ? 'Refund' : 'Payment',
                          ),
                        ),
                        DataCell(SelectableText(row['order_id'] ?? '-')),
                        DataCell(Text(_when(row['at'], time: true))),
                        _amount(row['amount']),
                        _amount(row['fee']),
                        _amount(row['net']),
                        DataCell(SelectableText(row['settlement_id'] ?? '-')),
                        DataCell(
                          AdminBadge(
                            _states[row['state']]!.$1,
                            tone: _states[row['state']]!.$2,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          if (pages > 1)
            AdminPagination(
              summary: '$_transactionTotal transactions',
              page: _page,
              pages: pages,
              onPrevious: _page > 1
                  ? () => _filter(state: _state, page: _page - 1)
                  : null,
              onNext: _page < pages
                  ? () => _filter(state: _state, page: _page + 1)
                  : null,
            ),
        ]),
      ],
    );
  }
}

/// Shared save handling for the two small entry dialogs.
mixin _SavingDialog<T extends StatefulWidget> on State<T> {
  final form = GlobalKey<FormState>();
  bool saving = false;
  String? error;

  Future<void> save(Future<void> Function() action) async {
    if (!form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await action();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = userError(e);
        });
      }
    }
  }

  List<Widget> buttons(VoidCallback onSave) => [
    TextButton(
      onPressed: saving ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    FilledButton(
      onPressed: saving ? null : onSave,
      child: saving
          ? const AdminSpinner(size: 16, color: Colors.white)
          : const Text('Save'),
    ),
  ];

  List<Widget> get errors => [
    if (error != null) ...[
      const SizedBox(height: 16),
      AdminAlert(child: Text(error!)),
    ],
  ];
}

class _BankCreditDialog extends StatefulWidget {
  final Map<String, dynamic> settlement;
  const _BankCreditDialog({required this.settlement});

  @override
  State<_BankCreditDialog> createState() => _BankCreditDialogState();
}

class _BankCreditDialogState extends State<_BankCreditDialog>
    with _SavingDialog {
  late final _reference = TextEditingController(
    text: widget.settlement['utr'] as String? ?? '',
  );
  late final _first = DateUtils.dateOnly(
    _ist(DateTime.parse(widget.settlement['at'] as String)),
  );
  late final _last = DateUtils.dateOnly(_ist(DateTime.now()));
  late DateTime _date = _first;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: _first,
      lastDate: _last,
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: const Text('Bank credit'),
    content: Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${_money.format(widget.settlement['amount'])}  /  ${widget.settlement['id']}',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          AdminField(
            label: 'Credit date',
            child: OutlinedButton.icon(
              onPressed: saving ? null : _pick,
              style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft),
              icon: const Icon(Icons.calendar_today_outlined, size: 16),
              label: Text(DateFormat('d MMM yyyy').format(_date)),
            ),
          ),
          const SizedBox(height: 16),
          AdminFormInput(
            controller: _reference,
            enabled: !saving,
            decoration: const InputDecoration(labelText: 'Bank reference'),
            validator: (value) => (value ?? '').trim().length < 4
                ? 'Enter the reference from the statement'
                : null,
          ),
          ...errors,
        ],
      ),
    ),
    actions: buttons(
      () => save(
        () => AdminApiService.saveBankCredit(
          widget.settlement['id'] as String,
          DateFormat('yyyy-MM-dd').format(_date),
          _reference.text.trim(),
        ),
      ),
    ),
  );
}

class _ReviewDialog extends StatefulWidget {
  final Map<String, dynamic> issue;
  const _ReviewDialog({required this.issue});

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> with _SavingDialog {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: const Text('Review difference'),
    content: Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.issue['label'] as String,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          Text(
            '${_money.format(widget.issue['amount'])}  /  ${widget.issue['reference']}',
          ),
          const SizedBox(height: 16),
          AdminFormInput(
            controller: _note,
            enabled: !saving,
            decoration: const InputDecoration(labelText: 'Resolution'),
            validator: (value) =>
                (value ?? '').trim().length < 4 ? 'Enter the resolution' : null,
          ),
          ...errors,
        ],
      ),
    ),
    actions: buttons(
      () => save(
        () => AdminApiService.reviewDifference(
          widget.issue['key'] as String,
          _note.text.trim(),
        ),
      ),
    ),
  );
}
