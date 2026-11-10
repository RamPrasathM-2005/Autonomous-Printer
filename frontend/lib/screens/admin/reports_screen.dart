import '../../widgets/admin/admin_table.dart';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../config/theme.dart';
import '../../widgets/admin/admin_controls.dart';
import '../../widgets/ui_feedback.dart';
import '../../widgets/admin/admin_spinner.dart';
import '../../services/admin_api_service.dart';
import '../../utils/download_helper.dart';
import '../../widgets/admin/stat_card.dart';
import 'admin_shell.dart';
import 'job_detail_dialog.dart';

class ReportsScreen extends StatefulWidget {
  final int? initialDepartmentId;
  final String? initialPrinterId;

  const ReportsScreen({
    super.key,
    this.initialDepartmentId,
    this.initialPrinterId,
  });

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Filter State
  String _periodPreset = 'this_month';
  DateTime? _customStartDate;
  DateTime? _customEndDate;
  int? _selectedDepartmentId;
  String? _selectedPrinterId;
  bool? _selectedColorMode;
  String? _selectedStatus;

  // Data State
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _reportData;

  // Inventory metadata for filters
  List<dynamic> _departments = [];
  List<dynamic> _printers = [];

  // Sorting state for Department Table
  String _deptSortField = 'pages';
  bool _deptSortAsc = false;

  // Sorting state for Printer Table
  String _printerSortField = 'pages';
  bool _printerSortAsc = false;

  // Job Logs State
  List<dynamic> _jobLogs = [];
  int _jobsTotal = 0;
  int _jobsPage = 1;
  final int _jobsPageSize = 15;
  int _jobsTotalPages = 1;
  bool _jobsLoading = false;
  String _jobSearchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  // User Demographics Drill-Down Toggle
  bool _showUserDrillDown = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _selectedDepartmentId = widget.initialDepartmentId;
    _selectedPrinterId = widget.initialPrinterId;
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        AdminApiService.getDepartments(),
        AdminApiService.getPrinters(),
      ]);
      _departments = results[0];
      _printers = results[1];
      await _fetchAnalyticsReport();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _fetchAnalyticsReport() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      String? startIso;
      String? endIso;
      if (_periodPreset == 'custom') {
        if (_customStartDate != null) {
          startIso = _customStartDate!.toIso8601String();
        }
        if (_customEndDate != null) endIso = _customEndDate!.toIso8601String();
      }

      // Also trigger getDepartmentReport to maintain compatibility with department-level auditing
      AdminApiService.getDepartmentReport(
        departmentId: _selectedDepartmentId,
        printerId: _selectedPrinterId,
        startDate: startIso,
        endDate: endIso,
        status: _selectedStatus,
        isColor: _selectedColorMode,
      ).catchError((_) => <String, dynamic>{});

      final data =
          await AdminApiService.getAnalyticsReport(
            departmentId: _selectedDepartmentId,
            printerId: _selectedPrinterId,
            period: _periodPreset != 'custom' ? _periodPreset : null,
            startDate: startIso,
            endDate: endIso,
            status: _selectedStatus,
            isColor: _selectedColorMode,
          ).catchError((_) async {
            final deptData = await AdminApiService.getDepartmentReport(
              departmentId: _selectedDepartmentId,
              printerId: _selectedPrinterId,
              startDate: startIso,
              endDate: endIso,
              status: _selectedStatus,
              isColor: _selectedColorMode,
            );
            return <String, dynamic>{
              'summary': deptData['summary'] ?? {},
              'volume_trend': <dynamic>[],
              'daily_activity': <dynamic>[],
              'department_performance': <dynamic>[],
              'printer_stats': deptData['printer_stats'] ?? [],
              'user_demographics': {
                'student_users': 0,
                'faculty_users': 0,
                'total_active_users':
                    (deptData['user_stats'] as List? ?? []).length,
                'avg_pages_per_user': 0.0,
                'active_users_list': deptData['user_stats'] ?? [],
              },
              'remarks': {'observations': [], 'recommendations': []},
            };
          });

      if (mounted) {
        setState(() {
          _reportData = data;
          _isLoading = false;
        });
      }

      await _fetchDetailedJobLogs();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _fetchDetailedJobLogs() async {
    setState(() => _jobsLoading = true);
    try {
      String? startIso;
      String? endIso;
      if (_periodPreset == 'custom') {
        if (_customStartDate != null) {
          startIso = _customStartDate!.toIso8601String();
        }
        if (_customEndDate != null) endIso = _customEndDate!.toIso8601String();
      }

      final res = await AdminApiService.getDetailedPrintJobs(
        departmentId: _selectedDepartmentId,
        printerId: _selectedPrinterId,
        status: _selectedStatus,
        isColor: _selectedColorMode,
        startDate: startIso,
        endDate: endIso,
        search: _jobSearchQuery.isNotEmpty ? _jobSearchQuery : null,
        page: _jobsPage,
        pageSize: _jobsPageSize,
      );

      if (mounted) {
        setState(() {
          _jobLogs = res['jobs'] as List? ?? [];
          _jobsTotal = res['total'] as int? ?? 0;
          _jobsTotalPages = res['total_pages'] as int? ?? 1;
          _jobsLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _jobsLoading = false);
      }
    }
  }

  // ----------------- DATE RANGE PICKER -----------------

  Future<void> _pickCustomDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2025, 1, 1),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _customStartDate != null && _customEndDate != null
          ? DateTimeRange(start: _customStartDate!, end: _customEndDate!)
          : DateTimeRange(
              start: now.subtract(const Duration(days: 30)),
              end: now,
            ),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppTheme.primary,
              onPrimary: Colors.white,
              onSurface: AppTheme.textPrimary,
            ),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: child!,
              ),
            ),
          ),
        );
      },
    );

    if (picked != null && mounted) {
      setState(() {
        _periodPreset = 'custom';
        _customStartDate = picked.start;
        _customEndDate = picked.end.add(
          const Duration(hours: 23, minutes: 59, seconds: 59),
        );
      });
      _fetchAnalyticsReport();
    }
  }

  // ----------------- EXPORT ACTIONS -----------------

  Future<void> _handleExport(String format) async {
    String? startIso;
    String? endIso;
    if (_periodPreset == 'custom') {
      if (_customStartDate != null) {
        startIso = _customStartDate!.toIso8601String();
      }
      if (_customEndDate != null) endIso = _customEndDate!.toIso8601String();
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Generating $format export, please wait...'),
        duration: const Duration(seconds: 2),
      ),
    );

    try {
      Uint8List bytes;
      String filename;
      final dateStr = DateFormat('yyyyMMdd').format(DateTime.now());

      if (format == 'PDF') {
        bytes = await AdminApiService.exportReportPdf(
          departmentId: _selectedDepartmentId,
          printerId: _selectedPrinterId,
          period: _periodPreset != 'custom' ? _periodPreset : null,
          startDate: startIso,
          endDate: endIso,
          status: _selectedStatus,
          isColor: _selectedColorMode,
        );
        filename = 'Achuppori_Management_Report_$dateStr.pdf';
      } else if (format == 'EXCEL') {
        bytes = await AdminApiService.exportReportExcel(
          departmentId: _selectedDepartmentId,
          printerId: _selectedPrinterId,
          period: _periodPreset != 'custom' ? _periodPreset : null,
          startDate: startIso,
          endDate: endIso,
          status: _selectedStatus,
          isColor: _selectedColorMode,
        );
        filename = 'Achuppori_Reconciliation_$dateStr.xlsx';
      } else {
        bytes = await AdminApiService.exportReportCsv(
          departmentId: _selectedDepartmentId,
          printerId: _selectedPrinterId,
          period: _periodPreset != 'custom' ? _periodPreset : null,
          startDate: startIso,
          endDate: endIso,
          status: _selectedStatus,
          isColor: _selectedColorMode,
          reportType: _selectedDepartmentId != null
              ? 'department'
              : 'department',
        );
        filename = 'Achuppori_Data_Export_$dateStr.csv';
      }

      await downloadFile(bytes, filename);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$format report downloaded successfully!'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export failed: $e'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    }
  }

  // ----------------- SCHEDULED REPORTS TRIGGER MODAL -----------------

  Future<void> _showScheduledDispatchDialog() async {
    bool isTriggering = false;
    Map<String, dynamic>? dispatchResult;
    String? dispatchError;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final succeeded = dispatchResult?['success'] == true;
          final recipients = (dispatchResult?['recipients'] as List?) ?? [];
          return PopScope(
            canPop: !isTriggering,
            child: AlertDialog(
              title: const Text('Email reports'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Reporting period: Last month'),
                      const SizedBox(height: 16),
                      if (isTriggering)
                        const Center(child: AdminSpinner())
                      else if (dispatchResult != null) ...[
                        Text(
                          '${dispatchResult!['dispatched_count']} reports sent.${succeeded ? '' : ' Some deliveries failed.'}',
                          style: TextStyle(
                            color: succeeded
                                ? AppTheme.success
                                : AppTheme.danger,
                          ),
                        ),
                        for (final recipient in recipients)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              '${recipient['role']}: ${(recipient['email']?.toString().isNotEmpty ?? false) ? recipient['email'] : 'Not configured'}'
                              ' ? ${recipient['status'] == 'DISPATCHED' ? 'Sent' : 'Failed'}',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ] else if (dispatchError != null)
                        Text(
                          dispatchError!,
                          style: const TextStyle(color: AppTheme.danger),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isTriggering
                      ? null
                      : () => Navigator.of(ctx).pop(),
                  child: const Text('Close'),
                ),
                FilledButton(
                  onPressed: isTriggering || dispatchResult != null
                      ? null
                      : () async {
                          setDialogState(() {
                            isTriggering = true;
                            dispatchError = null;
                          });
                          try {
                            final result =
                                await AdminApiService.triggerScheduledReports(
                                  period: 'last_month',
                                );
                            if (!ctx.mounted) return;
                            setDialogState(() {
                              isTriggering = false;
                              dispatchResult = result;
                            });
                          } catch (error) {
                            if (!ctx.mounted) return;
                            setDialogState(() {
                              isTriggering = false;
                              dispatchError = error.toString();
                            });
                          }
                        },
                  child: const Text('Send'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ----------------- MAIN BUILD -----------------

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      currentSection: AdminNavSection.reports,
      title: 'Department Reports',
      onRefresh: _fetchAnalyticsReport,
      body: _isLoading
          ? const AdminContentSkeleton(showMetrics: true)
          : _errorMessage != null
          ? _buildErrorView()
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeaderFilterToolbar(),
                  const SizedBox(height: 20),
                  _buildKPICardsGrid(),
                  const SizedBox(height: 24),
                  _buildVisualAnalyticsSection(),
                  const SizedBox(height: 24),
                  _buildTabbedTablesSection(),
                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppTheme.danger,
            size: 48,
          ),
          const SizedBox(height: 12),
          Text(
            _errorMessage ?? 'Failed to load report data',
            style: const TextStyle(color: AppTheme.danger, fontSize: 16),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
            onPressed: _fetchAnalyticsReport,
          ),
        ],
      ),
    );
  }

  // ----------------- TOP FILTER TOOLBAR -----------------

  Widget _buildHeaderFilterToolbar() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth > 950;
            final isMobile = constraints.maxWidth < 600;

            final scopeDropdown = AdminSelect<int?>(
              value: _selectedDepartmentId,
              decoration: InputDecoration(
                labelText: 'Reporting Scope',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                isDense: true,
              ),
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text(
                    'Overall College Report',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                ..._departments.map((d) {
                  return DropdownMenuItem<int?>(
                    value: d['id'] as int,
                    child: Text(
                      'Dept: ${d['name']} (${d['code']})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }),
              ],
              onChanged: (val) {
                setState(() => _selectedDepartmentId = val);
                _fetchAnalyticsReport();
              },
            );

            final printerDropdown = AdminSelect<String?>(
              value: _selectedPrinterId,
              decoration: InputDecoration(
                labelText: 'Printer Fleet',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                isDense: true,
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text(
                    'All Campus Printers',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ..._printers.map((p) {
                  return DropdownMenuItem<String?>(
                    value: p['id'].toString(),
                    child: Text(
                      p['display_name'] ?? p['id'].toString(),
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }),
              ],
              onChanged: (val) {
                setState(() => _selectedPrinterId = val);
                _fetchAnalyticsReport();
              },
            );

            final colorDropdown = AdminSelect<bool?>(
              value: _selectedColorMode,
              decoration: InputDecoration(
                labelText: 'Print Type',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem<bool?>(
                  value: null,
                  child: Text('All Formats', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem<bool?>(
                  value: false,
                  child: Text('Black & White', overflow: TextOverflow.ellipsis),
                ),
                DropdownMenuItem<bool?>(
                  value: true,
                  child: Text('Full Color', overflow: TextOverflow.ellipsis),
                ),
              ],
              onChanged: (val) {
                setState(() => _selectedColorMode = val);
                _fetchAnalyticsReport();
              },
            );

            final exportButtons = Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(
                    Icons.picture_as_pdf_rounded,
                    color: AppTheme.danger,
                    size: 16,
                  ),
                  label: const Text('PDF'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _handleExport('PDF'),
                ),
                OutlinedButton.icon(
                  icon: const Icon(
                    Icons.table_chart_rounded,
                    color: Color(0xFF107C41),
                    size: 16,
                  ),
                  label: const Text('Excel'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _handleExport('EXCEL'),
                ),
                OutlinedButton.icon(
                  icon: const Icon(
                    Icons.grid_on_rounded,
                    color: Colors.blueGrey,
                    size: 16,
                  ),
                  label: const Text('CSV'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () => _handleExport('CSV'),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.schedule_send_rounded, size: 16),
                  label: const Text('Email reports'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: _showScheduledDispatchDialog,
                ),
              ],
            );

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isWide)
                  Row(
                    children: [
                      Expanded(flex: 3, child: scopeDropdown),
                      const SizedBox(width: 12),
                      Expanded(flex: 3, child: printerDropdown),
                      const SizedBox(width: 12),
                      Expanded(flex: 2, child: colorDropdown),
                      const SizedBox(width: 12),
                      exportButtons,
                    ],
                  )
                else ...[
                  if (isMobile) ...[
                    scopeDropdown,
                    const SizedBox(height: 10),
                    printerDropdown,
                    const SizedBox(height: 10),
                    colorDropdown,
                  ] else
                    Row(
                      children: [
                        Expanded(child: scopeDropdown),
                        const SizedBox(width: 10),
                        Expanded(child: printerDropdown),
                        const SizedBox(width: 10),
                        Expanded(child: colorDropdown),
                      ],
                    ),
                  const SizedBox(height: 12),
                  exportButtons,
                ],
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Text(
                        'Period: ',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildPeriodPresetChip('Today', 'today'),
                      const SizedBox(width: 6),
                      _buildPeriodPresetChip('Yesterday', 'yesterday'),
                      const SizedBox(width: 6),
                      _buildPeriodPresetChip('This Week', 'this_week'),
                      const SizedBox(width: 6),
                      _buildPeriodPresetChip('This Month', 'this_month'),
                      const SizedBox(width: 6),
                      _buildPeriodPresetChip('Last Month', 'last_month'),
                      const SizedBox(width: 6),
                      _buildPeriodPresetChip('This Year', 'this_year'),
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(
                          Icons.calendar_today_rounded,
                          size: 14,
                          color: AppTheme.primary,
                        ),
                        label: Text(
                          _periodPreset == 'custom' &&
                                  _customStartDate != null &&
                                  _customEndDate != null
                              ? '${DateFormat('MMM d').format(_customStartDate!)} - ${DateFormat('MMM d, yyyy').format(_customEndDate!)}'
                              : 'Custom Range',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: _periodPreset == 'custom'
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: _periodPreset == 'custom'
                                ? AppTheme.primary
                                : AppTheme.textPrimary,
                          ),
                        ),
                        backgroundColor: _periodPreset == 'custom'
                            ? AppTheme.primary.withValues(alpha: 0.12)
                            : Colors.white,
                        side: BorderSide(
                          color: _periodPreset == 'custom'
                              ? AppTheme.primary
                              : AppTheme.adminBorder,
                        ),
                        onPressed: _pickCustomDateRange,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildPeriodPresetChip(String label, String presetKey) {
    final isSelected = _periodPreset == presetKey;
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      selected: isSelected,
      selectedColor: AppTheme.primary.withValues(alpha: 0.15),
      backgroundColor: Colors.white,
      labelStyle: TextStyle(
        color: isSelected ? AppTheme.primary : AppTheme.textPrimary,
      ),
      side: BorderSide(
        color: isSelected ? AppTheme.primary : AppTheme.adminBorder,
      ),
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _periodPreset = presetKey;
            _customStartDate = null;
            _customEndDate = null;
          });
          _fetchAnalyticsReport();
        }
      },
    );
  }

  // ----------------- EXECUTIVE KPI CARDS -----------------

  Widget _buildKPICardsGrid() {
    if (_reportData == null) return const SizedBox.shrink();
    final s = _reportData!['summary'] as Map<String, dynamic>? ?? {};
    final activePrinters = _reportData!['active_printers_count'] ?? 0;
    final activeDepts = _reportData!['active_departments_count'] ?? 0;
    final uDemo =
        _reportData!['user_demographics'] as Map<String, dynamic>? ?? {};

    final totalJobs = s['total_jobs'] ?? 0;
    final totalPages = s['total_pages'] ?? 0;
    final totalAmount = (s['total_amount'] as num?)?.toDouble() ?? 0.0;
    final successJobs = s['successful_jobs'] ?? 0;
    final failedJobs = (s['failed_jobs'] ?? 0) + (s['cancelled_jobs'] ?? 0);
    final decided = successJobs + (s['failed_jobs'] ?? 0);
    final successRate = decided > 0
        ? (successJobs / decided * 100).toStringAsFixed(1)
        : '100.0';

    final isDeptSelected = _selectedDepartmentId != null;

    final cards = isDeptSelected
        ? [
            StatCard(
              title: 'Reported Print Jobs',
              value: '$totalJobs',
              subtitle:
                  '${s['color_jobs'] ?? 0} color, ${s['bw_jobs'] ?? 0} B&W jobs',
              icon: Icons.print_rounded,
              iconColor: AppTheme.primary,
            ),
            StatCard(
              title: 'Pages printed',
              value: '$totalPages',
              subtitle:
                  '${s['color_pages'] ?? 0} color, ${s['bw_pages'] ?? 0} B&W pages',
              icon: Icons.description_rounded,
              iconColor: AppTheme.primary,
            ),
            StatCard(
              title: 'Order value',
              value: 'Rs. ${totalAmount.toStringAsFixed(2)}',
              subtitle:
                  'Average Rs. ${(totalJobs > 0 ? totalAmount / totalJobs : 0.0).toStringAsFixed(2)} per job',
              icon: Icons.currency_rupee_rounded,
              iconColor: const Color(0xFF10B981),
            ),
            StatCard(
              title: 'Success rate',
              value: '$successRate%',
              subtitle: '$successJobs completed, $failedJobs failed',
              icon: Icons.insights_rounded,
              iconColor: AppTheme.success,
            ),
            StatCard(
              title: 'Active users',
              value: '${uDemo['total_active_users'] ?? 0}',
              subtitle:
                  '${uDemo['faculty_count'] ?? 0} faculty, ${uDemo['student_count'] ?? 0} students',
              icon: Icons.people_alt_rounded,
              iconColor: const Color(0xFFF59E0B),
            ),
            StatCard(
              title: 'Pages per user',
              value: '${uDemo['avg_pages_per_user'] ?? 0.0}',
              icon: Icons.auto_stories_rounded,
              iconColor: AppTheme.primaryDark,
            ),
            StatCard(
              title: 'Active printers',
              value: '${(_reportData!['printer_stats'] as List? ?? []).length}',
              icon: Icons.dns_rounded,
              iconColor: const Color(0xFF0EA5E9),
            ),
            StatCard(
              title: 'Color pages',
              value:
                  '${totalPages > 0 ? ((s['color_pages'] ?? 0) / totalPages * 100).toStringAsFixed(1) : 0.0}%',
              subtitle: '${s['color_pages'] ?? 0} full color pages',
              icon: Icons.palette_rounded,
              iconColor: AppTheme.primary,
            ),
          ]
        : [
            StatCard(
              title: 'Reported Print Jobs',
              value: '$totalJobs',
              subtitle:
                  '${s['color_jobs'] ?? 0} color, ${s['bw_jobs'] ?? 0} B&W jobs',
              icon: Icons.print_rounded,
              iconColor: AppTheme.primary,
            ),
            StatCard(
              title: 'Pages printed',
              value: '$totalPages',
              subtitle:
                  '${s['color_pages'] ?? 0} color, ${s['bw_pages'] ?? 0} B&W pages',
              icon: Icons.description_rounded,
              iconColor: AppTheme.primary,
            ),
            StatCard(
              title: 'Order value',
              value: 'Rs. ${totalAmount.toStringAsFixed(2)}',
              icon: Icons.currency_rupee_rounded,
              iconColor: const Color(0xFF10B981),
            ),
            StatCard(
              title: 'Success rate',
              value: '$successRate%',
              subtitle: '$successJobs successful, $failedJobs failed',
              icon: Icons.check_circle_rounded,
              iconColor: AppTheme.success,
            ),
            StatCard(
              title: 'Active printers',
              value: '$activePrinters',
              icon: Icons.dns_rounded,
              iconColor: const Color(0xFF0EA5E9),
            ),
            StatCard(
              title: 'Active departments',
              value: '$activeDepts',
              icon: Icons.account_balance_rounded,
              iconColor: const Color(0xFFF59E0B),
            ),
            StatCard(
              title: 'Active users',
              value: '${uDemo['total_active_users'] ?? 0}',
              subtitle:
                  '${uDemo['student_count'] ?? 0} students, ${uDemo['faculty_count'] ?? 0} faculty',
              icon: Icons.people_outline_rounded,
              iconColor: AppTheme.primaryDark,
            ),
            StatCard(
              title: 'Pages per user',
              value: '${uDemo['avg_pages_per_user'] ?? 0.0} pgs',
              subtitle:
                  '${uDemo['avg_jobs_per_user'] ?? 0.0} print jobs per user',
              icon: Icons.analytics_rounded,
              iconColor: AppTheme.primary,
            ),
          ];

    return AdminMetrics(children: cards);
  }

  // ----------------- VISUAL ANALYTICS SECTION -----------------

  Widget _buildVisualAnalyticsSection() {
    if (_reportData == null) return const SizedBox.shrink();
    final monthlyTrends = (_reportData!['monthly_trends'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final dailyTrends = (_reportData!['daily_trends'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final deptPerformance =
        (_reportData!['department_performance'] as List? ?? [])
            .cast<Map<String, dynamic>>();
    final printerStats = (_reportData!['printer_stats'] as List? ?? [])
        .cast<Map<String, dynamic>>();
    final s = _reportData!['summary'] as Map<String, dynamic>? ?? {};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Visual Analytics',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth > 900;
            return Column(
              children: [
                // Row 1: Monthly Trend Chart & Color Ratio Donut
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: _buildMonthlyTrendCard(monthlyTrends),
                      ),
                      const SizedBox(width: 16),
                      Expanded(flex: 2, child: _buildColorBreakdownCard(s)),
                    ],
                  )
                else ...[
                  _buildMonthlyTrendCard(monthlyTrends),
                  const SizedBox(height: 16),
                  _buildColorBreakdownCard(s),
                ],
                const SizedBox(height: 16),

                // Row 2: Department Workload Distribution & Printer Utilization
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _buildDepartmentDistributionCard(
                          deptPerformance,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: _buildPrinterUtilizationCard(printerStats),
                      ),
                    ],
                  )
                else ...[
                  _buildDepartmentDistributionCard(deptPerformance),
                  const SizedBox(height: 16),
                  _buildPrinterUtilizationCard(printerStats),
                ],
                const SizedBox(height: 16),

                // Row 3: Daily Activity Timeline
                if (dailyTrends.isNotEmpty)
                  _buildDailyActivityCard(dailyTrends),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildMonthlyTrendCard(List<Map<String, dynamic>> trends) {
    int maxPages = 1;
    for (var t in trends) {
      final p = t['pages'] as int? ?? 0;
      if (p > maxPages) maxPages = p;
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Monthly Printing Volume Trend',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                Row(
                  children: [
                    CircleAvatar(radius: 4, backgroundColor: AppTheme.primary),
                    SizedBox(width: 4),
                    Text(
                      'Pages',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              height: 170,
              child: trends.isEmpty
                  ? const Center(
                      child: Text(
                        'No monthly records in window',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: trends.map((t) {
                        final pages = t['pages'] as int? ?? 0;
                        final label = t['period_label']?.toString() ?? '';
                        final heightFactor = maxPages > 0
                            ? (pages / maxPages).clamp(0.04, 1.0)
                            : 0.04;

                        return Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                '$pages',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.primary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 22,
                                height: 110 * heightFactor,
                                decoration: BoxDecoration(
                                  color: AppTheme.primary,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(4),
                                  ),
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      AppTheme.primary.withValues(alpha: 0.8),
                                      AppTheme.primary,
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 9.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColorBreakdownCard(Map<String, dynamic> s) {
    final total = (s['total_pages'] as int?) ?? 0;
    final colorPages = (s['color_pages'] as int?) ?? 0;
    final bwPages = (s['bw_pages'] as int?) ?? 0;

    final colorPct = total > 0 ? (colorPages / total * 100) : 0.0;
    final bwPct = total > 0 ? (bwPages / total * 100) : 0.0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Color vs Black & White Ratio',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 18),
            // Multi-segment horizontal bar
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 24,
                child: Row(
                  children: [
                    Expanded(
                      flex: (bwPages > 0 ? bwPages : (colorPages > 0 ? 0 : 1)),
                      child: Container(color: const Color(0xFF334155)),
                    ),
                    if (colorPages > 0)
                      Expanded(
                        flex: colorPages,
                        child: Container(color: AppTheme.primary),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Column(
                  children: [
                    const Row(
                      children: [
                        CircleAvatar(
                          radius: 5,
                          backgroundColor: Color(0xFF334155),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'B&W Pages',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$bwPages',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '${bwPct.toStringAsFixed(1)}%',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
                Column(
                  children: [
                    const Row(
                      children: [
                        CircleAvatar(
                          radius: 5,
                          backgroundColor: AppTheme.primary,
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Color Pages',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$colorPages',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '${colorPct.toStringAsFixed(1)}%',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDepartmentDistributionCard(List<Map<String, dynamic>> depts) {
    final topDepts = depts.take(5).toList();

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Department Printing Consumption',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 14),
            if (topDepts.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No department data available',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              )
            else
              ...topDepts.map((d) {
                final share =
                    (d['workload_share_pct'] as num?)?.toDouble() ?? 0.0;
                final pages = d['pages'] ?? 0;
                final name =
                    d['department_name'] ?? d['department_code'] ?? 'Dept';

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              name.toString(),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '$pages pgs (${share.toStringAsFixed(1)}%)',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (share / 100.0).clamp(0.0, 1.0),
                          backgroundColor: const Color(0xFFF1F5F9),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppTheme.primary,
                          ),
                          minHeight: 8,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildPrinterUtilizationCard(List<Map<String, dynamic>> printers) {
    final topPrinters = printers.take(5).toList();

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Printer Fleet Workload & Telemetry',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 14),
            if (topPrinters.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No printer hardware records',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              )
            else
              ...topPrinters.map((p) {
                final util =
                    (p['utilization_percentage'] as num?)?.toDouble() ?? 0.0;
                final pages = p['total_pages'] ?? 0;
                final name = p['printer_name'] ?? 'Station';
                final status = p['status'] ?? 'ONLINE';
                final isOnline = status == 'ONLINE' || status == 'READY';

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 4,
                                backgroundColor: isOnline
                                    ? AppTheme.success
                                    : AppTheme.danger,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                name.toString(),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '$pages pgs (${util.toStringAsFixed(1)}%)',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (util / 100.0).clamp(0.0, 1.0),
                          backgroundColor: const Color(0xFFF1F5F9),
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFF0EA5E9),
                          ),
                          minHeight: 8,
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyActivityCard(List<Map<String, dynamic>> daily) {
    int maxJobs = 1;
    for (var d in daily) {
      final j = d['jobs'] as int? ?? 0;
      if (j > maxJobs) maxJobs = j;
    }

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Daily Printing Activity Timeline',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                Text(
                  'Jobs / Day',
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: daily.map((d) {
                  final jobs = d['jobs'] as int? ?? 0;
                  final label = d['period_label']?.toString() ?? '';
                  final hFactor = maxJobs > 0
                      ? (jobs / maxJobs).clamp(0.05, 1.0)
                      : 0.05;

                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Tooltip(
                        message: '$label: $jobs jobs (${d['pages']} pages)',
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Container(
                              height: 90 * hFactor,
                              decoration: BoxDecoration(
                                color: jobs > 0
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFE2E8F0),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              label.split(' ').last,
                              style: const TextStyle(
                                fontSize: 8,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ----------------- TABBED PERFORMANCE TABLES -----------------

  Widget _buildTabbedTablesSection() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppTheme.adminBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AdminTabs(
              controller: _tabController,
              labels: [
                'Departments (${(_reportData!['department_performance'] as List? ?? []).length})',
                'Printers (${(_reportData!['printer_stats'] as List? ?? []).length})',
                'Jobs ($_jobsTotal)',
                'Users',
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 540,
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildDepartmentPerformanceTable(),
                  _buildPrinterTelemetryTable(),
                  _buildDetailedJobLogsView(),
                  _buildUserDemographicsView(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 1. Department Summary Table
  Widget _buildDepartmentPerformanceTable() {
    final list = List<Map<String, dynamic>>.from(
      _reportData!['department_performance'] as List? ?? [],
    );

    // Sort list
    list.sort((a, b) {
      dynamic va = a[_deptSortField];
      dynamic vb = b[_deptSortField];
      if (va is String) {
        return _deptSortAsc ? va.compareTo(vb) : vb.compareTo(va);
      } else {
        num na = va as num? ?? 0;
        num nb = vb as num? ?? 0;
        return _deptSortAsc ? na.compareTo(nb) : nb.compareTo(na);
      }
    });

    if (list.isEmpty) {
      return const Center(
        child: Text(
          'No department printing records for selected filters.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      child: AdminTable(
        table: DataTable(
          sortColumnIndex: _getDeptSortColumnIndex(),
          sortAscending: _deptSortAsc,
          headingRowColor: WidgetStateProperty.all(AppTheme.adminTableHeader),
          columns: [
            DataColumn(
              label: const Text(
                'Department Code',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'department_code';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Department Name',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'department_name';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Jobs',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'jobs';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Total Pages',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'pages';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Revenue (INR)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'revenue';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Color Pages',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'color_pages';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'B&W Pages',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'bw_pages';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Workload Share %',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'workload_share_pct';
                _deptSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Active Users',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _deptSortField = 'active_users';
                _deptSortAsc = asc;
              }),
            ),
          ],
          rows: list.map((d) {
            final rev = (d['revenue'] as num?)?.toDouble() ?? 0.0;
            final share = (d['workload_share_pct'] as num?)?.toDouble() ?? 0.0;

            return DataRow(
              cells: [
                DataCell(
                  Text(
                    d['department_code']?.toString() ?? '-',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                DataCell(Text(d['department_name']?.toString() ?? '-')),
                DataCell(Text('${d['jobs'] ?? 0}')),
                DataCell(
                  Text(
                    '${d['pages'] ?? 0}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primary,
                    ),
                  ),
                ),
                DataCell(Text('Rs. ${rev.toStringAsFixed(2)}')),
                DataCell(Text('${d['color_pages'] ?? 0}')),
                DataCell(Text('${d['bw_pages'] ?? 0}')),
                DataCell(Text('${share.toStringAsFixed(1)}%')),
                DataCell(Text('${d['active_users'] ?? 0}')),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  int _getDeptSortColumnIndex() {
    switch (_deptSortField) {
      case 'department_code':
        return 0;
      case 'department_name':
        return 1;
      case 'jobs':
        return 2;
      case 'pages':
        return 3;
      case 'revenue':
        return 4;
      case 'color_pages':
        return 5;
      case 'bw_pages':
        return 6;
      case 'workload_share_pct':
        return 7;
      case 'active_users':
        return 8;
      default:
        return 3;
    }
  }

  // 2. Printer Telemetry Table
  Widget _buildPrinterTelemetryTable() {
    final list = List<Map<String, dynamic>>.from(
      _reportData!['printer_stats'] as List? ?? [],
    );

    list.sort((a, b) {
      dynamic va = a[_printerSortField];
      dynamic vb = b[_printerSortField];
      if (va is String) {
        return _printerSortAsc ? va.compareTo(vb) : vb.compareTo(va);
      } else {
        num na = va as num? ?? 0;
        num nb = vb as num? ?? 0;
        return _printerSortAsc ? na.compareTo(nb) : nb.compareTo(na);
      }
    });

    if (list.isEmpty) {
      return const Center(
        child: Text(
          'No printer hardware records for selected filters.',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      child: AdminTable(
        table: DataTable(
          sortColumnIndex: _getPrinterSortColumnIndex(),
          sortAscending: _printerSortAsc,
          headingRowColor: WidgetStateProperty.all(AppTheme.adminTableHeader),
          columns: [
            DataColumn(
              label: const Text(
                'Printer Station',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'printer_name';
                _printerSortAsc = asc;
              }),
            ),
            const DataColumn(
              label: Text(
                'CUPS Queue',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const DataColumn(
              label: Text(
                'Status',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            DataColumn(
              label: const Text(
                'Jobs',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'total_jobs';
                _printerSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Total Pages',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'total_pages';
                _printerSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Utilization %',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'utilization_percentage';
                _printerSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Success Rate %',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'success_rate';
                _printerSortAsc = asc;
              }),
            ),
            DataColumn(
              label: const Text(
                'Revenue (INR)',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              numeric: true,
              onSort: (idx, asc) => setState(() {
                _printerSortField = 'total_amount';
                _printerSortAsc = asc;
              }),
            ),
          ],
          rows: list.map((p) {
            final rev = (p['total_amount'] as num?)?.toDouble() ?? 0.0;
            final util =
                (p['utilization_percentage'] as num?)?.toDouble() ?? 0.0;
            final sRate = (p['success_rate'] as num?)?.toDouble() ?? 100.0;
            final status = p['status']?.toString() ?? 'ONLINE';
            final isOnline = status == 'ONLINE' || status == 'READY';

            return DataRow(
              cells: [
                DataCell(
                  Text(
                    p['printer_name']?.toString() ?? '-',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                DataCell(Text(p['cups_printer_name']?.toString() ?? '-')),
                DataCell(
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: (isOnline ? AppTheme.success : AppTheme.danger)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      status,
                      style: TextStyle(
                        color: isOnline ? AppTheme.success : AppTheme.danger,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                DataCell(Text('${p['total_jobs'] ?? 0}')),
                DataCell(
                  Text(
                    '${p['total_pages'] ?? 0}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primary,
                    ),
                  ),
                ),
                DataCell(Text('${util.toStringAsFixed(1)}%')),
                DataCell(Text('${sRate.toStringAsFixed(1)}%')),
                DataCell(Text('Rs. ${rev.toStringAsFixed(2)}')),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }

  int _getPrinterSortColumnIndex() {
    switch (_printerSortField) {
      case 'printer_name':
        return 0;
      case 'total_jobs':
        return 3;
      case 'total_pages':
        return 4;
      case 'utilization_percentage':
        return 5;
      case 'success_rate':
        return 6;
      case 'total_amount':
        return 7;
      default:
        return 4;
    }
  }

  // 3. Print Job Audit Logs
  Widget _buildDetailedJobLogsView() {
    return Column(
      children: [
        // Search and pagination toolbar
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText:
                        'Search by document name, user, roll no, or job ID...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _jobSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _jobSearchQuery = '';
                                _jobsPage = 1;
                              });
                              _fetchDetailedJobLogs();
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    isDense: true,
                  ),
                  onSubmitted: (val) {
                    setState(() {
                      _jobSearchQuery = val.trim();
                      _jobsPage = 1;
                    });
                    _fetchDetailedJobLogs();
                  },
                ),
              ),
              const SizedBox(width: 12),
              IconButton.filled(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                onPressed: _fetchDetailedJobLogs,
                tooltip: 'Refresh Job Logs',
              ),
            ],
          ),
        ),

        // Table
        Expanded(
          child: _jobsLoading
              ? const Center(child: AdminSpinner())
              : _jobLogs.isEmpty
              ? const Center(
                  child: Text(
                    'No print job records found.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: AdminTable(
                    table: DataTable(
                      headingRowColor: WidgetStateProperty.all(
                        AppTheme.adminTableHeader,
                      ),
                      columns: const [
                        DataColumn(
                          label: Text(
                            'Job ID',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Timestamp',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Document',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'User / Roll',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Department',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Printer',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Pages',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          numeric: true,
                        ),
                        DataColumn(
                          label: Text(
                            'Type',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Amount',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          numeric: true,
                        ),
                        DataColumn(
                          label: Text(
                            'Status',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataColumn(
                          label: Text(
                            'Actions',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                      rows: _jobLogs.map((job) {
                        final status = job['status']?.toString() ?? 'PENDING';
                        final isSuccess = status == 'COMPLETED';
                        final isFailed =
                            status == 'FAILED' || status == 'FINAL_FAILED';
                        final color = isSuccess
                            ? AppTheme.success
                            : (isFailed ? AppTheme.danger : AppTheme.warning);
                        final amount =
                            (job['amount'] as num?)?.toDouble() ?? 0.0;

                        return DataRow(
                          cells: [
                            DataCell(
                              Text(
                                (job['id']?.toString() ?? '').substring(0, 8),
                                style: const TextStyle(fontFamily: 'monospace'),
                              ),
                            ),
                            DataCell(
                              Text(job['created_at']?.toString() ?? '-'),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 160,
                                ),
                                child: Text(
                                  job['document_name']?.toString() ?? '-',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            DataCell(
                              Text(
                                job['user_roll_number'] ??
                                    job['user_name'] ??
                                    'Walk-in',
                              ),
                            ),
                            DataCell(Text(job['department_name'] ?? '-')),
                            DataCell(Text(job['printer_name'] ?? '-')),
                            DataCell(Text('${job['pages'] ?? 1}')),
                            DataCell(
                              Text(job['is_color'] == true ? 'Color' : 'B&W'),
                            ),
                            DataCell(Text('Rs. ${amount.toStringAsFixed(2)}')),
                            DataCell(
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  status,
                                  style: TextStyle(
                                    color: color,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            DataCell(
                              IconButton(
                                icon: const Icon(
                                  Icons.info_outline_rounded,
                                  size: 18,
                                  color: AppTheme.primary,
                                ),
                                onPressed: () {
                                  showDialog(
                                    context: context,
                                    builder: (_) => JobDetailDialog(
                                      jobId: job['id'].toString(),
                                    ),
                                  );
                                },
                                tooltip: 'Inspect Job Diagnostic Audit',
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
        ),

        // Pagination row
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing ${((_jobsPage - 1) * _jobsPageSize) + 1} - ${(_jobsPage * _jobsPageSize).clamp(0, _jobsTotal)} of $_jobsTotal jobs',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded),
                    onPressed: _jobsPage > 1
                        ? () {
                            setState(() => _jobsPage--);
                            _fetchDetailedJobLogs();
                          }
                        : null,
                  ),
                  Text(
                    'Page $_jobsPage of $_jobsTotalPages',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded),
                    onPressed: _jobsPage < _jobsTotalPages
                        ? () {
                            setState(() => _jobsPage++);
                            _fetchDetailedJobLogs();
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // 4. User Demographics & Audit Drill-Down
  Widget _buildUserDemographicsView() {
    final ud = _reportData!['user_demographics'] as Map<String, dynamic>? ?? {};
    final userStats = List<Map<String, dynamic>>.from(
      _reportData!['user_stats'] as List? ?? [],
    );

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Demographics Overview Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.adminTableHeader,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.adminBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      color: AppTheme.primary,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Institutional User Demographics (Privacy Protected)',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Achuppori prioritizes student privacy and administrative decision-making over individual user ranking. Aggregate participation metrics are summarized below:',
                  style: TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildDemographicPill(
                      'Faculty Users',
                      '${ud['faculty_count'] ?? 0}',
                      AppTheme.primary,
                    ),
                    _buildDemographicPill(
                      'Student Users',
                      '${ud['student_count'] ?? 0}',
                      const Color(0xFF10B981),
                    ),
                    _buildDemographicPill(
                      'Guest / Walk-in Orders',
                      '${ud['guest_count'] ?? 0}',
                      const Color(0xFFF59E0B),
                    ),
                    _buildDemographicPill(
                      'Total Active Users',
                      '${ud['total_active_users'] ?? 0}',
                      AppTheme.primary,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Optional Misuse Audit Drill-Down
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Disciplinary & Misuse Audit Drill-down',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  Text(
                    'Reveal individual user print logs only when investigating quota exhaustion or network misuse.',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                icon: Icon(
                  _showUserDrillDown
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: 16,
                ),
                label: Text(
                  _showUserDrillDown
                      ? 'Hide User Details'
                      : 'Expand User Details',
                ),
                onPressed: () {
                  setState(() => _showUserDrillDown = !_showUserDrillDown);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (_showUserDrillDown) ...[
            if (userStats.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    'No individual user records available.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ),
              )
            else
              AdminTable(
                table: DataTable(
                  headingRowColor: WidgetStateProperty.all(
                    AppTheme.adminTableHeader,
                  ),
                  columns: const [
                    DataColumn(
                      label: Text(
                        'User Name',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    DataColumn(
                      label: Text(
                        'Roll / ID',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    DataColumn(
                      label: Text(
                        'Email',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    DataColumn(
                      label: Text(
                        'Role',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    DataColumn(
                      label: Text(
                        'Total Jobs',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      numeric: true,
                    ),
                    DataColumn(
                      label: Text(
                        'Pages',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      numeric: true,
                    ),
                    DataColumn(
                      label: Text(
                        'Color',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      numeric: true,
                    ),
                    DataColumn(
                      label: Text(
                        'B&W',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      numeric: true,
                    ),
                    DataColumn(
                      label: Text(
                        'Success %',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      numeric: true,
                    ),
                  ],
                  rows: userStats.map((u) {
                    final sRate =
                        (u['success_rate'] as num?)?.toDouble() ?? 100.0;
                    return DataRow(
                      cells: [
                        DataCell(Text(u['user_name']?.toString() ?? 'User')),
                        DataCell(Text(u['roll_number']?.toString() ?? '-')),
                        DataCell(Text(u['email']?.toString() ?? '-')),
                        DataCell(Text(u['role']?.toString() ?? 'STUDENT')),
                        DataCell(Text('${u['total_jobs'] ?? 0}')),
                        DataCell(
                          Text(
                            '${u['total_pages'] ?? 0}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        DataCell(Text('${u['color_pages'] ?? 0}')),
                        DataCell(Text('${u['bw_pages'] ?? 0}')),
                        DataCell(Text('${sRate.toStringAsFixed(1)}%')),
                      ],
                    );
                  }).toList(),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildDemographicPill(String title, String val, Color color) {
    return Column(
      children: [
        Text(
          val,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 20,
            color: color,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          title,
          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
      ],
    );
  }
}
