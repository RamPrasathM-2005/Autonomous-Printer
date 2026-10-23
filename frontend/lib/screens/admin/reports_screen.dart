import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../config/theme.dart';
import '../../services/admin_api_service.dart';
import '../../utils/download_helper.dart';
import '../../widgets/admin/stat_card.dart';
import 'admin_shell.dart';
import 'job_detail_dialog.dart';

class ReportsScreen extends StatefulWidget {
  final int? initialDepartmentId;
  final String? initialPrinterId;

  const ReportsScreen({super.key, this.initialDepartmentId, this.initialPrinterId});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  String? _errorMessage;

  List<Map<String, dynamic>> _departments = [];
  List<dynamic> _printers = [];
  int? _selectedDepartmentId;
  int? _selectedUserId;
  String? _selectedPrinterId;
  String _datePreset = 'all'; // 'all', 'today', '7d', '30d', 'month', 'custom'
  DateTime? _customStartDate;
  DateTime? _customEndDate;
  String? _selectedStatus; // null for all, 'COMPLETED', 'FAILED', 'CANCELLED'
  bool? _isColor; // null for all, true for color, false for bw

  Map<String, dynamic>? _reportData;

  // Phase 4: Detailed Print Jobs state
  List<dynamic> _jobs = [];
  int _jobsTotal = 0;
  int _jobsPage = 1;
  final int _jobsPageSize = 10;
  int _jobsTotalPages = 1;
  bool _isLoadingJobs = false;
  String _jobSearchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _selectedDepartmentId = widget.initialDepartmentId;
    _selectedPrinterId = widget.initialPrinterId;
    _initData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    try {
      final depts = await AdminApiService.getDepartments();
      final printers = await AdminApiService.getPrinters();
      if (mounted) {
        setState(() {
          _departments = depts;
          _printers = printers;
        });
      }
    } catch (_) {}
    await Future.wait([
      _loadReport(),
      _loadJobs(page: 1),
    ]);
  }

  String? _getStartDateForPreset() {
    final now = DateTime.now();
    switch (_datePreset) {
      case 'today':
        return DateTime(now.year, now.month, now.day).toIso8601String();
      case '7d':
        return now.subtract(const Duration(days: 7)).toIso8601String();
      case '30d':
        return now.subtract(const Duration(days: 30)).toIso8601String();
      case 'month':
        return DateTime(now.year, now.month, 1).toIso8601String();
      case 'all':
      default:
        return null;
    }
  }

  String? _getStartDate() {
    if (_datePreset == 'custom') {
      if (_customStartDate == null) return null;
      final s = _customStartDate!;
      return DateTime(s.year, s.month, s.day, 0, 0, 0).toIso8601String();
    }
    return _getStartDateForPreset();
  }

  String? _getEndDate() {
    if (_datePreset == 'custom') {
      if (_customEndDate == null) return null;
      final e = _customEndDate!;
      return DateTime(e.year, e.month, e.day, 23, 59, 59).toIso8601String();
    }
    if (_datePreset == 'today') {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day, 23, 59, 59).toIso8601String();
    }
    return null;
  }

  String _getPeriodDescription() {
    switch (_datePreset) {
      case 'today':
        return 'Today';
      case '7d':
        return 'Last 7 Days';
      case '30d':
        return 'Last 30 Days';
      case 'month':
        return 'This Month';
      case 'custom':
        if (_customStartDate != null && _customEndDate != null) {
          return '${DateFormat('dd MMM yyyy').format(_customStartDate!)} - ${DateFormat('dd MMM yyyy').format(_customEndDate!)}';
        } else if (_customStartDate != null) {
          return 'From ${DateFormat('dd MMM yyyy').format(_customStartDate!)}';
        } else if (_customEndDate != null) {
          return 'Until ${DateFormat('dd MMM yyyy').format(_customEndDate!)}';
        }
        return 'Custom Date Range';
      case 'all':
      default:
        return 'All Time';
    }
  }

  String _getSelectedDeptName() {
    if (_selectedDepartmentId == null) return 'All Departments';
    final dept = _departments.firstWhere(
      (d) => d['id'] == _selectedDepartmentId,
      orElse: () => {},
    );
    return dept['name'] ?? 'Department #$_selectedDepartmentId';
  }

  Map<String, dynamic>? _getSelectedPrinter() {
    if (_selectedPrinterId == null) return null;
    try {
      final item = _printers.firstWhere(
        (p) => p['id'] == _selectedPrinterId,
      );
      return item as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  String _getSelectedPrinterName() {
    if (_selectedPrinterId == null) return 'All Printers';
    final p = _getSelectedPrinter();
    if (p == null || p.isEmpty) return 'Printer $_selectedPrinterId';
    return p['display_name'] ?? p['id'];
  }

  Future<void> _loadReport() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final data = await AdminApiService.getDepartmentReport(
        departmentId: _selectedDepartmentId,
        userId: _selectedUserId,
        printerId: _selectedPrinterId,
        startDate: _getStartDate(),
        endDate: _getEndDate(),
        status: _selectedStatus,
        isColor: _isColor,
      );
      if (mounted) {
        setState(() {
          _reportData = data;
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

  Future<void> _loadJobs({int page = 1}) async {
    setState(() {
      _isLoadingJobs = true;
      _jobsPage = page;
    });

    try {
      final res = await AdminApiService.getDetailedPrintJobs(
        departmentId: _selectedDepartmentId,
        userId: _selectedUserId,
        printerId: _selectedPrinterId,
        status: _selectedStatus,
        isColor: _isColor,
        startDate: _getStartDate(),
        endDate: _getEndDate(),
        search: _jobSearchQuery,
        page: page,
        pageSize: _jobsPageSize,
      );
      if (mounted) {
        setState(() {
          _jobs = res['jobs'] as List? ?? [];
          _jobsTotal = (res['total'] as num?)?.toInt() ?? 0;
          _jobsTotalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
          _isLoadingJobs = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingJobs = false;
        });
      }
    }
  }

  void _onFilterChanged() {
    _loadReport();
    _loadJobs(page: 1);
  }

  Future<void> _showExportDialog() async {
    bool isExporting = false;
    String? exportStatus;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primarySurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.file_download_outlined, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              const Text('Export Administrative Report', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select your preferred document format. The generated file will include all active department and job filters.',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceSubtle,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.tune_rounded, size: 16, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Scope: ${_getSelectedDeptName()}  •  Period: ${_getPeriodDescription()}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (isExporting) ...[
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24.0),
                      child: Column(
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          Text(exportStatus ?? 'Generating export file...',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                ] else ...[
                  // Option 1: Excel
                  InkWell(
                    onTap: () async {
                      setDialogState(() {
                        isExporting = true;
                        exportStatus = 'Compiling multi-sheet Excel workbook...';
                      });
                      try {
                        final bytes = await AdminApiService.exportReportExcel(
                          departmentId: _selectedDepartmentId,
                          startDate: _getStartDate(),
                          endDate: _getEndDate(),
                          userId: _selectedUserId,
                          printerId: _selectedPrinterId,
                          status: _selectedStatus,
                          isColor: _isColor,
                        );
                        final dateStr = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
                        await downloadFile(bytes, 'Achuppori_Report_$dateStr.xlsx');
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Excel workbook downloaded successfully!'),
                              backgroundColor: AppTheme.success,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          isExporting = false;
                        });
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('Export failed: $e'), backgroundColor: AppTheme.danger),
                          );
                        }
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.border),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF107C41).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.table_chart_rounded, color: Color(0xFF107C41), size: 24),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Excel Workbook (.xlsx)',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                SizedBox(height: 2),
                                Text(
                                  '4 Sheets: Executive Summary, Departments, User Statistics, and Audit Logs',
                                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.arrow_forward_ios, size: 14, color: AppTheme.textMuted),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Option 2: PDF
                  InkWell(
                    onTap: () async {
                      setDialogState(() {
                        isExporting = true;
                        exportStatus = 'Generating executive printable PDF...';
                      });
                      try {
                        final bytes = await AdminApiService.exportReportPdf(
                          departmentId: _selectedDepartmentId,
                          startDate: _getStartDate(),
                          endDate: _getEndDate(),
                          userId: _selectedUserId,
                          printerId: _selectedPrinterId,
                          status: _selectedStatus,
                          isColor: _isColor,
                        );
                        final dateStr = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
                        await downloadFile(bytes, 'Achuppori_Report_$dateStr.pdf');
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Executive PDF report downloaded successfully!'),
                              backgroundColor: AppTheme.success,
                            ),
                          );
                        }
                      } catch (e) {
                        setDialogState(() {
                          isExporting = false;
                        });
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text('Export failed: $e'), backgroundColor: AppTheme.danger),
                          );
                        }
                      }
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.border),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.danger.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.picture_as_pdf_rounded, color: AppTheme.danger, size: 24),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Printable PDF Report (.pdf)',
                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                SizedBox(height: 2),
                                Text(
                                  'A4 printable executive layout with branded header and metric cards',
                                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.arrow_forward_ios, size: 14, color: AppTheme.textMuted),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isExporting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCustomDateRangePicker() async {
    DateTime tempStart = _customStartDate ?? DateTime.now().subtract(const Duration(days: 7));
    DateTime tempEnd = _customEndDate ?? DateTime.now();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primarySurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.calendar_month_rounded, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Select Custom Date Range', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    SizedBox(height: 2),
                    Text(
                      'Specify From (start) and To (end) dates for filtering & report extraction',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontWeight: FontWeight.normal),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 8),
                Row(
                  children: [
                    // FROM DATE BOX
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: tempStart,
                            firstDate: DateTime(2020),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                            helpText: 'Select From Date (Start)',
                          );
                          if (picked != null) {
                            setDialogState(() {
                              tempStart = picked;
                              if (tempStart.isAfter(tempEnd)) {
                                tempEnd = tempStart;
                              }
                            });
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.event_outlined, size: 14, color: AppTheme.primary),
                                  SizedBox(width: 6),
                                  Text(
                                    'FROM (START)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.textMuted,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                DateFormat('dd MMM yyyy').format(tempStart),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Icon(Icons.arrow_forward_rounded, size: 20, color: AppTheme.textMuted),
                    ),

                    // TO DATE BOX
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: tempEnd.isBefore(tempStart) ? tempStart : tempEnd,
                            firstDate: tempStart,
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                            helpText: 'Select To Date (End)',
                          );
                          if (picked != null) {
                            setDialogState(() {
                              tempEnd = picked;
                            });
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceSubtle,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.event_available_outlined, size: 14, color: AppTheme.success),
                                  SizedBox(width: 6),
                                  Text(
                                    'TO (END)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.textMuted,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                DateFormat('dd MMM yyyy').format(tempEnd),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Quick range shortcuts
                const Text(
                  'Quick Range Presets',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildPresetChip('Today', () {
                      final now = DateTime.now();
                      setDialogState(() {
                        tempStart = DateTime(now.year, now.month, now.day);
                        tempEnd = now;
                      });
                    }),
                    _buildPresetChip('Last 7 Days', () {
                      final now = DateTime.now();
                      setDialogState(() {
                        tempStart = now.subtract(const Duration(days: 7));
                        tempEnd = now;
                      });
                    }),
                    _buildPresetChip('Last 30 Days', () {
                      final now = DateTime.now();
                      setDialogState(() {
                        tempStart = now.subtract(const Duration(days: 30));
                        tempEnd = now;
                      });
                    }),
                    _buildPresetChip('This Month', () {
                      final now = DateTime.now();
                      setDialogState(() {
                        tempStart = DateTime(now.year, now.month, 1);
                        tempEnd = now;
                      });
                    }),
                    _buildPresetChip('Calendar Range...', () async {
                      final range = await showDateRangePicker(
                        context: ctx,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                        initialDateRange: DateTimeRange(start: tempStart, end: tempEnd),
                        helpText: 'Select Date Range on Calendar',
                      );
                      if (range != null) {
                        setDialogState(() {
                          tempStart = range.start;
                          tempEnd = range.end;
                        });
                      }
                    }),
                  ],
                ),
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                if (_customStartDate == null && _datePreset == 'custom') {
                  setState(() => _datePreset = 'all');
                }
              },
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              icon: const Icon(Icons.check_rounded, size: 16),
              label: const Text('Apply Filter', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () {
                if (tempStart.isAfter(tempEnd)) {
                  final swap = tempStart;
                  tempStart = tempEnd;
                  tempEnd = swap;
                }
                Navigator.of(ctx).pop();
                setState(() {
                  _customStartDate = tempStart;
                  _customEndDate = tempEnd;
                  _datePreset = 'custom';
                });
                _onFilterChanged();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPresetChip(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.surfaceSubtle,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.border),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textPrimary)),
      ),
    );
  }

  Widget _buildFilterToolbar() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: AppTheme.border),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
            // Department Selector
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int?>(
                  value: _selectedDepartmentId,
                  hint: const Text('Department: All Departments', style: TextStyle(fontSize: 13)),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Department: All Departments', style: TextStyle(fontSize: 13)),
                    ),
                    if (_selectedDepartmentId != null &&
                        !_departments.any((d) => d['id'] == _selectedDepartmentId))
                      DropdownMenuItem<int?>(
                        value: _selectedDepartmentId,
                        child: Text(
                          'Dept: ${_reportData?['summary']?['department_name'] ?? 'Department #$_selectedDepartmentId'}',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ..._departments.map((d) {
                      return DropdownMenuItem<int?>(
                        value: d['id'] as int?,
                        child: Text('Dept: ${d['name']} (${d['code']})', style: const TextStyle(fontSize: 13)),
                      );
                    }),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedDepartmentId = val);
                    _onFilterChanged();
                  },
                ),
              ),
            ),

            // Printer Selector
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  value: _selectedPrinterId,
                  hint: const Text('Printer: All Printers', style: TextStyle(fontSize: 13)),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Printer: All Printers', style: TextStyle(fontSize: 13)),
                    ),
                    if (_selectedPrinterId != null &&
                        !_printers.any((p) => p['id'] == _selectedPrinterId))
                      DropdownMenuItem<String?>(
                        value: _selectedPrinterId,
                        child: Text(
                          'Printer: $_selectedPrinterId',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ..._printers.map((p) {
                      final name = p['display_name'] ?? p['id'] ?? 'Printer';
                      final queue = p['cups_printer_name'] ?? '';
                      final isReady = p['status'] == 'ONLINE' || p['printer_status'] == 'READY';
                      return DropdownMenuItem<String?>(
                        value: p['id'] as String?,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.circle,
                              size: 7,
                              color: isReady ? AppTheme.success : AppTheme.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              queue.isNotEmpty ? 'Printer: $name ($queue)' : 'Printer: $name',
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedPrinterId = val);
                    _onFilterChanged();
                  },
                ),
              ),
            ),

            // Date Range Preset
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: _datePreset,
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Period: All Time', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'today', child: Text('Period: Today', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: '7d', child: Text('Period: Last 7 Days', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: '30d', child: Text('Period: Last 30 Days', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'month', child: Text('Period: This Month', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'custom', child: Text('Period: Custom Date Range', style: TextStyle(fontSize: 13))),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      if (val == 'custom') {
                        _showCustomDateRangePicker();
                      } else {
                        setState(() {
                          _datePreset = val;
                          _customStartDate = null;
                          _customEndDate = null;
                        });
                        _onFilterChanged();
                      }
                    }
                  },
                ),
              ),
            ),

            // Custom Date Range Specification Button
            if (_datePreset == 'custom')
              InkWell(
                onTap: _showCustomDateRangePicker,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppTheme.primary.withOpacity(0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.date_range_rounded, size: 16, color: AppTheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        _customStartDate != null && _customEndDate != null
                            ? 'From: ${DateFormat('dd MMM yyyy').format(_customStartDate!)}  To: ${DateFormat('dd MMM yyyy').format(_customEndDate!)}'
                            : 'Specify From & To Dates...',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.primary),
                      ),
                      const SizedBox(width: 6),
                      const Icon(Icons.edit_calendar_outlined, size: 15, color: AppTheme.primary),
                    ],
                  ),
                ),
              ),

            // Status Filter
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String?>(
                  value: _selectedStatus,
                  items: const [
                    DropdownMenuItem(value: null, child: Text('Status: All Statuses', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'COMPLETED', child: Text('Status: Completed', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'FAILED', child: Text('Status: Failed', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: 'CANCELLED', child: Text('Status: Cancelled', style: TextStyle(fontSize: 13))),
                  ],
                  onChanged: (val) {
                    setState(() => _selectedStatus = val);
                    _onFilterChanged();
                  },
                ),
              ),
            ),

            // Color / B&W Filter
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: AppTheme.surfaceSubtle,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<bool?>(
                  value: _isColor,
                  items: const [
                    DropdownMenuItem(value: null, child: Text('Type: Color & B&W', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: true, child: Text('Type: Color Only', style: TextStyle(fontSize: 13))),
                    DropdownMenuItem(value: false, child: Text('Type: B&W Only', style: TextStyle(fontSize: 13))),
                  ],
                  onChanged: (val) {
                    setState(() => _isColor = val);
                    _onFilterChanged();
                  },
                ),
              ),
            ),

            // Reset Filter Button
            if (_selectedDepartmentId != null ||
                _selectedUserId != null ||
                _selectedPrinterId != null ||
                _datePreset != 'all' ||
                _customStartDate != null ||
                _customEndDate != null ||
                _selectedStatus != null ||
                _isColor != null ||
                _jobSearchQuery.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.clear_all_rounded, size: 16),
                label: const Text('Reset All Filters'),
                onPressed: () {
                  setState(() {
                    _selectedDepartmentId = null;
                    _selectedUserId = null;
                    _selectedPrinterId = null;
                    _datePreset = 'all';
                    _customStartDate = null;
                    _customEndDate = null;
                    _selectedStatus = null;
                    _isColor = null;
                    _jobSearchQuery = '';
                    _searchController.clear();
                  });
                  _onFilterChanged();
                },
              ),

            // Export Action Button
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              icon: const Icon(Icons.file_download_outlined, size: 16),
              label: const Text('Export Report', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              onPressed: _showExportDialog,
            ),
          ],
        ),

        // Active Drill-down Chips
        if (_selectedUserId != null || _selectedPrinterId != null || (_datePreset == 'custom' && _customStartDate != null && _customEndDate != null)) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              if (_datePreset == 'custom' && _customStartDate != null && _customEndDate != null)
                InputChip(
                  label: Text(
                    'Period: ${DateFormat('dd MMM yyyy').format(_customStartDate!)} – ${DateFormat('dd MMM yyyy').format(_customEndDate!)}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  avatar: const Icon(Icons.date_range_rounded, size: 16, color: AppTheme.primary),
                  onDeleted: () {
                    setState(() {
                      _datePreset = 'all';
                      _customStartDate = null;
                      _customEndDate = null;
                    });
                    _onFilterChanged();
                  },
                ),
              if (_selectedUserId != null)
                InputChip(
                  label: Text('User Filter: ID #$_selectedUserId', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  avatar: const Icon(Icons.person, size: 16),
                  onDeleted: () {
                    setState(() => _selectedUserId = null);
                    _onFilterChanged();
                  },
                ),
              if (_selectedPrinterId != null)
                InputChip(
                  label: Text('Printer: ${_getSelectedPrinterName()}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  avatar: const Icon(Icons.print, size: 16),
                  onDeleted: () {
                    setState(() => _selectedPrinterId = null);
                    _onFilterChanged();
                  },
                ),
            ],
          ),
        ],
      ],
    ),
  ),
);
}

  Widget _buildPrinterSpecificContextBanner() {
    final p = _getSelectedPrinter();
    final name = p != null ? (p['display_name'] ?? _selectedPrinterId) : _selectedPrinterId;
    final queue = p != null ? (p['cups_printer_name'] ?? 'CUPS Queue') : 'CUPS Queue';
    final location = p != null ? (p['location'] ?? 'Station') : 'Station';
    final isOnline = p != null && (p['status'] == 'ONLINE' || p['printer_status'] == 'READY');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.primarySurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.primary.withOpacity(0.35)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.primary.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.print_rounded, color: AppTheme.primary, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Printer Specific Report: $name',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: isOnline ? AppTheme.successSurface : AppTheme.dangerSurface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 7, color: isOnline ? AppTheme.success : AppTheme.danger),
                          const SizedBox(width: 4),
                          Text(
                            isOnline ? 'Online / Ready' : 'Offline',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isOnline ? AppTheme.success : AppTheme.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  'Queue: $queue  •  Location: $location  •  Metrics and logs filtered specifically for this hardware station.',
                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            icon: const Icon(Icons.analytics_outlined, size: 16),
            label: const Text('Detailed Report Modal'),
            onPressed: () => _showPrinterReportDialog(_selectedPrinterId!),
          ),
          const SizedBox(width: 6),
          IconButton(
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: 'Clear Printer Filter',
            onPressed: () {
              setState(() => _selectedPrinterId = null);
              _onFilterChanged();
            },
          ),
        ],
      ),
    );
  }


  Widget _buildSummaryKpiGrid(Map<String, dynamic> summary) {
    final jobs = '${summary['total_jobs'] ?? 0}';
    final pages = '${summary['total_pages'] ?? 0}';
    final success = '${summary['successful_jobs'] ?? 0}';
    final failed = '${summary['failed_jobs'] ?? 0}';
    final avgPages = '${summary['avg_pages_per_job'] ?? 0}';
    final amount = '₹${summary['total_amount'] ?? 0}';

    final totalJobs = (summary['total_jobs'] as num?)?.toInt() ?? 0;
    final succJobs = (summary['successful_jobs'] as num?)?.toInt() ?? 0;
    final successRate = totalJobs > 0 ? (succJobs / totalJobs * 100).toStringAsFixed(1) : '100';

    return LayoutBuilder(
      builder: (context, constraints) {
        int crossAxisCount = 4;
        if (constraints.maxWidth < 650) {
          crossAxisCount = 1;
        } else if (constraints.maxWidth < 1100) {
          crossAxisCount = 2;
        }

        final cards = [
          StatCard(
            title: 'Reported Print Jobs',
            value: jobs,
            icon: Icons.receipt_long_rounded,
            iconColor: AppTheme.primary,
            subtitle: 'Matching criteria',
          ),
          StatCard(
            title: 'Total Pages Printed',
            value: pages,
            icon: Icons.file_copy_rounded,
            iconColor: const Color(0xFF0891B2),
            subtitle: 'Cumulative sheet count',
          ),
          StatCard(
            title: 'Successful Jobs',
            value: success,
            icon: Icons.check_circle_rounded,
            iconColor: AppTheme.success,
            badge: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.successSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.successBorder),
              ),
              child: Text(
                '$successRate%',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.success),
              ),
            ),
            subtitle: 'Completion reliability',
          ),
          StatCard(
            title: 'Failed / Cancelled',
            value: failed,
            icon: Icons.cancel_rounded,
            iconColor: AppTheme.danger,
            subtitle: 'Unsuccessful attempts',
          ),
          StatCard(
            title: 'Average Pages / Job',
            value: avgPages,
            icon: Icons.bar_chart_rounded,
            iconColor: const Color(0xFF7C3AED),
            subtitle: 'Mean document length',
          ),
          StatCard(
            title: 'Billing Value',
            value: amount,
            icon: Icons.currency_rupee_rounded,
            iconColor: const Color(0xFFD97706),
            subtitle: 'Calculated tariff',
          ),
        ];

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisSpacing: 16,
            crossAxisSpacing: 16,
            childAspectRatio: crossAxisCount == 1 ? 2.6 : (crossAxisCount == 2 ? 1.8 : 1.45),
          ),
          itemCount: cards.length,
          itemBuilder: (context, i) => cards[i],
        );
      },
    );
  }

  Widget _buildVisualBreakdowns(Map<String, dynamic> summary) {
    final colorPages = (summary['color_pages'] as num?)?.toInt() ?? 0;
    final bwPages = (summary['bw_pages'] as num?)?.toInt() ?? 0;
    final totalPages = colorPages + bwPages;
    final colorPct = totalPages > 0 ? (colorPages / totalPages * 100).toStringAsFixed(1) : '0.0';
    final bwPct = totalPages > 0 ? (bwPages / totalPages * 100).toStringAsFixed(1) : '100.0';

    final succJobs = (summary['successful_jobs'] as num?)?.toInt() ?? 0;
    final failJobs = ((summary['failed_jobs'] as num?)?.toInt() ?? 0) + ((summary['cancelled_jobs'] as num?)?.toInt() ?? 0);
    final totalDecided = succJobs + failJobs;
    final successRate = totalDecided > 0 ? (succJobs / totalDecided * 100).toStringAsFixed(1) : '100.0';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 800;

        final colorCard = Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppTheme.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.palette_outlined, color: Color(0xFF9333EA), size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Color vs. Black & White Pages',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 14,
                    child: Row(
                      children: [
                        Expanded(
                          flex: totalPages > 0 ? colorPages : 0,
                          child: Container(color: const Color(0xFF9333EA)),
                        ),
                        Expanded(
                          flex: totalPages > 0 ? bwPages : 1,
                          child: Container(color: const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Color: $colorPages pages ($colorPct%)',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF7E22CE))),
                    Text('B&W: $bwPages pages ($bwPct%)',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
        );

        final healthCard = Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppTheme.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.verified_outlined, color: AppTheme.success, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Job Success & Reliability Ratio',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 14,
                    child: Row(
                      children: [
                        Expanded(
                          flex: totalDecided > 0 ? succJobs : 1,
                          child: Container(color: AppTheme.success),
                        ),
                        Expanded(
                          flex: totalDecided > 0 ? failJobs : 0,
                          child: Container(color: AppTheme.danger),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Successful: $succJobs ($successRate%)',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.success)),
                    Text('Failed / Cancelled: $failJobs',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.danger)),
                  ],
                ),
              ],
            ),
          ),
        );

        if (isNarrow) {
          return Column(
            children: [
              colorCard,
              const SizedBox(height: 16),
              healthCard,
            ],
          );
        }

        return Row(
          children: [
            Expanded(child: colorCard),
            const SizedBox(width: 16),
            Expanded(child: healthCard),
          ],
        );
      },
    );
  }

  Widget _buildUserStatsTable(List<dynamic> users) {
    if (users.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        alignment: Alignment.center,
        child: const Text('No user records found for the selected period.', style: TextStyle(color: AppTheme.textMuted)),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(AppTheme.surfaceSubtle),
        columns: const [
          DataColumn(label: Text('User', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('ID / Roll No', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Jobs Submitted', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Total Pages', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Color Pages', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('B&W Pages', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Success Rate', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Action', style: TextStyle(fontWeight: FontWeight.w700))),
        ],
        rows: users.map((u) {
          final sRate = u['success_rate']?.toString() ?? '100';
          return DataRow(
            cells: [
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(u['user_name'] ?? 'User', style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (u['email'] != null)
                      Text(u['email'], style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ],
                ),
              ),
              DataCell(Text(u['roll_number'] ?? '-')),
              DataCell(Text('${u['total_jobs'] ?? 0}')),
              DataCell(Text('${u['total_pages'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w700))),
              DataCell(Text('${u['color_pages'] ?? 0}', style: const TextStyle(color: Color(0xFF7E22CE), fontWeight: FontWeight.w600))),
              DataCell(Text('${u['bw_pages'] ?? 0}')),
              DataCell(
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.successSurface,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('$sRate%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.success)),
                ),
              ),
              DataCell(
                IconButton(
                  icon: const Icon(Icons.receipt_long_outlined, size: 18, color: AppTheme.primary),
                  tooltip: 'View print jobs for this user',
                  onPressed: () {
                    setState(() {
                      _selectedUserId = u['user_id'];
                      _tabController.animateTo(2);
                    });
                    _loadJobs(page: 1);
                  },
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPrinterUtilizationTable(List<dynamic> printers) {
    if (printers.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        alignment: Alignment.center,
        child: const Text('No printer workload recorded for this criteria.', style: TextStyle(color: AppTheme.textMuted)),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(AppTheme.surfaceSubtle),
        columns: const [
          DataColumn(label: Text('Printer Hardware Station', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Jobs Handled', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Pages Dispatched', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Tariff / Revenue', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Workload Share', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Reliability', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Report Actions', style: TextStyle(fontWeight: FontWeight.w700))),
        ],
        rows: printers.map((p) {
          final util = p['utilization_percentage']?.toString() ?? '0';
          final sRate = p['success_rate']?.toString() ?? '100';
          final pid = p['printer_id']?.toString() ?? '';
          final pName = p['printer_name'] ?? 'Printer';
          final cupsName = p['cups_printer_name'] ?? '-';
          final isOnline = p['status'] == 'ONLINE' || p['printer_status'] == 'READY';
          final totalJobs = p['total_jobs'] ?? 0;
          final succJobs = p['successful_jobs'] ?? totalJobs;
          final failedJobs = p['failed_jobs'] ?? 0;
          final totalPages = p['total_pages'] ?? 0;
          final colorPages = p['color_pages'] ?? 0;
          final bwPages = p['bw_pages'] ?? (totalPages - colorPages);
          final amount = p['total_amount'] != null ? '₹${p['total_amount']}' : '₹0.0';

          return DataRow(
            cells: [
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Icon(Icons.print_outlined, size: 16, color: AppTheme.primary),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(pName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          'Queue: $cupsName',
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              DataCell(
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: isOnline ? AppTheme.successSurface : AppTheme.dangerSurface,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 6, color: isOnline ? AppTheme.success : AppTheme.danger),
                      const SizedBox(width: 4),
                      Text(
                        isOnline ? 'Online' : 'Offline',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isOnline ? AppTheme.success : AppTheme.danger,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('$totalJobs jobs', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      '$succJobs ok${failedJobs > 0 ? ', $failedJobs fail' : ''}',
                      style: TextStyle(fontSize: 11, color: failedJobs > 0 ? AppTheme.danger : AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('$totalPages pages', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      'Color: $colorPages | BW: $bwPages',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              ),
              DataCell(
                Text(amount, style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFD97706))),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 45,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: ((p['utilization_percentage'] as num?)?.toDouble() ?? 0) / 100,
                          backgroundColor: AppTheme.surfaceSubtle,
                          color: AppTheme.primary,
                          minHeight: 6,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('$util%'),
                  ],
                ),
              ),
              DataCell(
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.successSurface,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text('$sRate%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.success)),
                ),
              ),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.assessment_outlined, size: 18, color: AppTheme.primary),
                      tooltip: 'Printer Specific Report Modal',
                      onPressed: () => _showPrinterReportDialog(pid),
                    ),
                    IconButton(
                      icon: const Icon(Icons.filter_alt_outlined, size: 18, color: Color(0xFF7C3AED)),
                      tooltip: 'Filter Entire Dashboard to this Printer',
                      onPressed: () {
                        setState(() => _selectedPrinterId = pid);
                        _onFilterChanged();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.receipt_long_outlined, size: 18, color: AppTheme.textSecondary),
                      tooltip: 'View jobs on this printer',
                      onPressed: () {
                        setState(() {
                          _selectedPrinterId = pid;
                          _tabController.animateTo(2);
                        });
                        _loadJobs(page: 1);
                      },
                    ),
                  ],
                ),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildJobStatusChip(String status) {
    Color bg;
    Color text;

    switch (status.toUpperCase()) {
      case 'COMPLETED':
        bg = AppTheme.successSurface;
        text = AppTheme.success;
        break;
      case 'FAILED':
      case 'FINAL_FAILED':
        bg = AppTheme.dangerSurface;
        text = AppTheme.danger;
        break;
      case 'CANCELLED':
        bg = AppTheme.warningSurface;
        text = AppTheme.warning;
        break;
      case 'PRINTING':
        bg = AppTheme.primarySurface;
        text = AppTheme.primary;
        break;
      case 'QUEUED':
      default:
        bg = AppTheme.surfaceSubtle;
        text = AppTheme.textSecondary;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: text),
      ),
    );
  }

  Widget _buildJobsTable() {
    if (_isLoadingJobs) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2),
            SizedBox(height: 12),
            Text('Querying print job audit logs...', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
          ],
        ),
      );
    }

    return Column(
      children: [
        // Search and page controls bar
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              SizedBox(
                width: 320,
                height: 38,
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search doc, user, or job ID...',
                    hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _jobSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _jobSearchQuery = '');
                              _loadJobs(page: 1);
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                    filled: true,
                    fillColor: AppTheme.surfaceSubtle,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppTheme.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: AppTheme.border)),
                  ),
                  onSubmitted: (val) {
                    setState(() => _jobSearchQuery = val);
                    _loadJobs(page: 1);
                  },
                ),
              ),
              Row(
                children: [
                  Text(
                    'Showing ${(_jobs.isEmpty ? 0 : (_jobsPage - 1) * _jobsPageSize + 1)} - ${((_jobsPage - 1) * _jobsPageSize + _jobs.length)} of $_jobsTotal',
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _jobsPage > 1 ? () => _loadJobs(page: _jobsPage - 1) : null,
                    tooltip: 'Previous page',
                  ),
                  Text('$_jobsPage / $_jobsTotalPages', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _jobsPage < _jobsTotalPages ? () => _loadJobs(page: _jobsPage + 1) : null,
                    tooltip: 'Next page',
                  ),
                ],
              ),
            ],
          ),
        ),

        // Jobs Data Table
        Expanded(
          child: _jobs.isEmpty
              ? Container(
                  alignment: Alignment.center,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.inbox_outlined, size: 40, color: AppTheme.textMuted),
                      SizedBox(height: 8),
                      Text('No print jobs match the selected filter criteria.', style: TextStyle(color: AppTheme.textSecondary)),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SingleChildScrollView(
                    child: DataTable(
                      headingRowColor: WidgetStateProperty.all(AppTheme.surfaceSubtle),
                      columns: const [
                        DataColumn(label: Text('Job ID', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Document', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('User / Dept', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Station', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Specs', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Submitted', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Finished / Cancelled', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Amount', style: TextStyle(fontWeight: FontWeight.w700))),
                        DataColumn(label: Text('Action', style: TextStyle(fontWeight: FontWeight.w700))),
                      ],
                      rows: _jobs.map((job) {
                        final status = job['status'] ?? 'QUEUED';
                        final isColor = job['is_color'] == true;
                        final isFinished = status == 'COMPLETED' || status == 'CANCELLED' || status == 'FAILED' || status == 'FINAL_FAILED';
                        final finishedText = job['completed_at'] ?? (isFinished ? '-' : 'In Progress');

                        return DataRow(
                          cells: [
                            DataCell(
                              Text(job['id'] ?? '-', style: const TextStyle(fontWeight: FontWeight.w700, fontFamily: 'monospace', fontSize: 12)),
                            ),
                            DataCell(
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: Text(
                                  job['document_name'] ?? 'Document',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                              ),
                            ),
                            DataCell(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(job['user_name'] ?? 'User', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                                  Text(job['department_name'] ?? 'General', style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                                ],
                              ),
                            ),
                            DataCell(
                              Text(job['printer_name'] ?? 'Local Station', style: const TextStyle(fontSize: 12)),
                            ),
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${job['pages']}p (${job['copies']}x)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isColor ? const Color(0xFFFAF5FF) : AppTheme.surfaceSubtle,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: isColor ? const Color(0xFFE9D5FF) : AppTheme.border),
                                    ),
                                    child: Text(
                                      isColor ? 'C' : 'B/W',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: isColor ? const Color(0xFF7E22CE) : AppTheme.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            DataCell(_buildJobStatusChip(status)),
                            DataCell(
                              Text(job['created_at']?.toString() ?? '', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                            ),
                            DataCell(
                              Text(
                                finishedText,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: status == 'CANCELLED'
                                      ? AppTheme.warning
                                      : (status == 'FAILED' || status == 'FINAL_FAILED'
                                          ? AppTheme.danger
                                          : (job['completed_at'] != null ? AppTheme.textPrimary : AppTheme.textMuted)),
                                ),
                              ),
                            ),
                            DataCell(Text('₹${job['amount'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
                            DataCell(
                              IconButton(
                                icon: const Icon(Icons.visibility_outlined, size: 18, color: AppTheme.primary),
                                tooltip: 'Inspect print job details',
                                onPressed: () {
                                  showDialog(
                                    context: context,
                                    builder: (ctx) => JobDetailDialog(
                                      jobId: job['id'],
                                      initialData: job,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  void _showPrinterReportDialog(String printerId) {
    showDialog(
      context: context,
      builder: (ctx) => _PrinterSpecificReportModal(
        printerId: printerId,
        startDate: _getStartDate(),
        endDate: _getEndDate(),
        status: _selectedStatus,
        isColor: _isColor,
        onFilterToPrinter: (pid) {
          setState(() => _selectedPrinterId = pid);
          _onFilterChanged();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _reportData != null ? (_reportData!['summary'] as Map<String, dynamic>?) : null;
    final String reportHeaderTitle;
    if (_selectedPrinterId != null) {
      reportHeaderTitle = 'Printer Report: ${_getSelectedPrinterName()}';
    } else if (summary != null && summary['department_name'] != null) {
      reportHeaderTitle = 'Report: ${summary['department_name']}';
    } else {
      reportHeaderTitle = 'Department Printing Reports';
    }

    return AdminShell(
      currentSection: AdminNavSection.reports,
      title: 'Department Reports',
      onRefresh: _loadReport,
      body: _isLoading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(strokeWidth: 2),
                  SizedBox(height: 16),
                  Text('Compiling department report analytics...'),
                ],
              ),
            )
          : _errorMessage != null
              ? Center(
                  child: Card(
                    margin: const EdgeInsets.all(24),
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.danger, size: 48),
                          const SizedBox(height: 16),
                          Text('Unable to generate report',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          Text(_errorMessage!, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textSecondary)),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            onPressed: () {
                              if (_errorMessage?.contains('sign in') == true || _errorMessage?.contains('token') == true) {
                                Navigator.of(context).pushReplacementNamed('/admin/login');
                              } else {
                                _loadReport();
                              }
                            },
                            icon: Icon((_errorMessage?.contains('sign in') == true || _errorMessage?.contains('token') == true)
                                ? Icons.login_rounded
                                : Icons.refresh_rounded),
                            label: Text((_errorMessage?.contains('sign in') == true || _errorMessage?.contains('token') == true)
                                ? 'Sign In as Admin'
                                : 'Retry'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                reportHeaderTitle,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textPrimary,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Comprehensive print consumption, user ranking, and printer hardware statistics.',
                                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              _loadReport();
                              _loadJobs(page: _jobsPage);
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Refresh'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Filter Toolbar
                      _buildFilterToolbar(),
                      const SizedBox(height: 20),

                      // Dedicated Printer Specific Banner if a printer is selected
                      if (_selectedPrinterId != null) ...[
                        _buildPrinterSpecificContextBanner(),
                        const SizedBox(height: 20),
                      ],

                      // KPI Cards
                      if (summary != null) ...[
                        _buildSummaryKpiGrid(summary),
                        const SizedBox(height: 24),
                        _buildVisualBreakdowns(summary),
                        const SizedBox(height: 24),
                      ],

                      // Tabbed Detailed Tables (User stats, Printer utilization & Detailed Print Jobs)
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: AppTheme.border),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              TabBar(
                                controller: _tabController,
                                labelColor: AppTheme.primary,
                                unselectedLabelColor: AppTheme.textSecondary,
                                indicatorColor: AppTheme.primary,
                                tabs: [
                                  Tab(
                                    text:
                                        'User-wise Statistics (${(_reportData!['user_stats'] as List? ?? []).length})',
                                  ),
                                  Tab(
                                    text:
                                        'Printer Reports (${(_reportData!['printer_stats'] as List? ?? []).length})',
                                  ),
                                  Tab(
                                    text: 'Detailed Print Jobs ($_jobsTotal)',
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                height: 520,
                                child: TabBarView(
                                  controller: _tabController,
                                  children: [
                                    _buildUserStatsTable(_reportData!['user_stats'] ?? []),
                                    _buildPrinterUtilizationTable(_reportData!['printer_stats'] ?? []),
                                    _buildJobsTable(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

class _PrinterSpecificReportModal extends StatefulWidget {
  final String printerId;
  final String? startDate;
  final String? endDate;
  final String? status;
  final bool? isColor;
  final ValueChanged<String> onFilterToPrinter;

  const _PrinterSpecificReportModal({
    required this.printerId,
    this.startDate,
    this.endDate,
    this.status,
    this.isColor,
    required this.onFilterToPrinter,
  });

  @override
  State<_PrinterSpecificReportModal> createState() => _PrinterSpecificReportModalState();
}

class _PrinterSpecificReportModalState extends State<_PrinterSpecificReportModal> with SingleTickerProviderStateMixin {
  late TabController _modalTabCtrl;
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _data;
  bool _isExporting = false;

  @override
  void initState() {
    super.initState();
    _modalTabCtrl = TabController(length: 2, vsync: this);
    _fetch();
  }

  @override
  void dispose() {
    _modalTabCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final res = await AdminApiService.getPrinterSpecificReport(
        printerId: widget.printerId,
        startDate: widget.startDate,
        endDate: widget.endDate,
        status: widget.status,
        isColor: widget.isColor,
      );
      if (mounted) {
        setState(() {
          _data = res;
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

  Future<void> _exportPdf() async {
    setState(() => _isExporting = true);
    try {
      final bytes = await AdminApiService.exportReportPdf(
        printerId: widget.printerId,
        startDate: widget.startDate,
        endDate: widget.endDate,
        status: widget.status,
        isColor: widget.isColor,
      );
      final dateStr = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      await downloadFile(bytes, 'Printer_${widget.printerId}_Report_$dateStr.pdf');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Printer PDF report exported successfully!'), backgroundColor: AppTheme.success),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _exportExcel() async {
    setState(() => _isExporting = true);
    try {
      final bytes = await AdminApiService.exportReportExcel(
        printerId: widget.printerId,
        startDate: widget.startDate,
        endDate: widget.endDate,
        status: widget.status,
        isColor: widget.isColor,
      );
      final dateStr = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      await downloadFile(bytes, 'Printer_${widget.printerId}_Report_$dateStr.xlsx');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Printer Excel report exported successfully!'), backgroundColor: AppTheme.success),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final printer = _data?['printer'] as Map<String, dynamic>?;
    final summary = _data?['summary'] as Map<String, dynamic>?;
    final userStats = (_data?['user_stats'] as List? ?? []);
    final recentJobs = (_data?['recent_jobs'] as List? ?? []);

    final pName = printer?['printer_name'] ?? summary?['printer_name'] ?? 'Printer #${widget.printerId}';
    final cupsName = printer?['cups_printer_name'] ?? summary?['cups_printer_name'] ?? '-';
    final isOnline = (printer?['status'] == 'ONLINE' || printer?['status'] == 'READY');
    final deptName = printer?['department_name'] ?? 'General Station';
    final location = printer?['location'] ?? 'Station Location';

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.primarySurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.print_rounded, color: AppTheme.primary, size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              pName,
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isOnline ? AppTheme.successSurface : AppTheme.dangerSurface,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.circle, size: 6, color: isOnline ? AppTheme.success : AppTheme.danger),
                                  const SizedBox(width: 4),
                                  Text(
                                    isOnline ? 'Online / Active' : 'Offline',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: isOnline ? AppTheme.success : AppTheme.danger,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Queue: $cupsName • Dept: $deptName • Location: $location',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Divider(height: 24),

              // Body
              Expanded(
                child: _isLoading
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(strokeWidth: 2),
                            SizedBox(height: 16),
                            Text('Loading printer specific report metrics...'),
                          ],
                        ),
                      )
                    : _errorMessage != null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.error_outline_rounded, color: AppTheme.danger, size: 40),
                                const SizedBox(height: 12),
                                Text(_errorMessage!, style: const TextStyle(color: AppTheme.textSecondary)),
                                const SizedBox(height: 16),
                                FilledButton(onPressed: _fetch, child: const Text('Retry')),
                              ],
                            ),
                          )
                        : SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // KPI Summary Row
                                Row(
                                  children: [
                                    Expanded(
                                      child: _buildMiniStatCard(
                                        'Total Jobs',
                                        '${summary?['total_jobs'] ?? 0}',
                                        '${summary?['successful_jobs'] ?? 0} ok, ${summary?['failed_jobs'] ?? 0} fail',
                                        Icons.receipt_long_rounded,
                                        AppTheme.primary,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _buildMiniStatCard(
                                        'Total Pages',
                                        '${summary?['total_pages'] ?? 0}',
                                        'Color: ${summary?['color_pages'] ?? 0} | BW: ${summary?['bw_pages'] ?? 0}',
                                        Icons.file_copy_rounded,
                                        const Color(0xFF0891B2),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _buildMiniStatCard(
                                        'Reliability',
                                        '${summary?['success_rate'] ?? 100}%',
                                        'Completion rate',
                                        Icons.check_circle_rounded,
                                        AppTheme.success,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: _buildMiniStatCard(
                                        'Tariff / Value',
                                        '₹${summary?['total_amount'] ?? 0}',
                                        '${summary?['avg_pages_per_job'] ?? 0} avg pages/job',
                                        Icons.currency_rupee_rounded,
                                        const Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),

                                // Tabs: User activity & Recent Jobs on this printer
                                Container(
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: TabBar(
                                    controller: _modalTabCtrl,
                                    labelColor: AppTheme.primary,
                                    unselectedLabelColor: AppTheme.textSecondary,
                                    indicatorColor: AppTheme.primary,
                                    tabs: [
                                      Tab(text: 'Users on this Printer (${userStats.length})'),
                                      Tab(text: 'Recent Print Jobs (${recentJobs.length})'),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),

                                SizedBox(
                                  height: 280,
                                  child: TabBarView(
                                    controller: _modalTabCtrl,
                                    children: [
                                      // Tab 1: User Stats
                                      userStats.isEmpty
                                          ? const Center(child: Text('No users recorded on this printer.', style: TextStyle(color: AppTheme.textMuted)))
                                          : SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: DataTable(
                                                headingRowHeight: 38,
                                                dataRowMinHeight: 38,
                                                dataRowMaxHeight: 44,
                                                columns: const [
                                                  DataColumn(label: Text('User / Student', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Roll No', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Jobs Handled', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Pages', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Reliability', style: TextStyle(fontWeight: FontWeight.w700))),
                                                ],
                                                rows: userStats.map((u) {
                                                  return DataRow(
                                                    cells: [
                                                      DataCell(Text(u['user_name'] ?? 'User', style: const TextStyle(fontWeight: FontWeight.w600))),
                                                      DataCell(Text(u['roll_number'] ?? '-')),
                                                      DataCell(Text('${u['total_jobs'] ?? 0}')),
                                                      DataCell(Text('${u['total_pages'] ?? 0}')),
                                                      DataCell(Text('${u['success_rate'] ?? 100}%', style: const TextStyle(color: AppTheme.success, fontWeight: FontWeight.bold))),
                                                    ],
                                                  );
                                                }).toList(),
                                              ),
                                            ),

                                      // Tab 2: Recent Jobs
                                      recentJobs.isEmpty
                                          ? const Center(child: Text('No print jobs found for this printer.', style: TextStyle(color: AppTheme.textMuted)))
                                          : SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: DataTable(
                                                headingRowHeight: 38,
                                                dataRowMinHeight: 38,
                                                dataRowMaxHeight: 44,
                                                columns: const [
                                                  DataColumn(label: Text('Job ID', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Document', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('User', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Pages', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
                                                  DataColumn(label: Text('Time', style: TextStyle(fontWeight: FontWeight.w700))),
                                                ],
                                                rows: recentJobs.map((j) {
                                                  final status = j['status']?.toString() ?? 'QUEUED';
                                                  return DataRow(
                                                    cells: [
                                                      DataCell(Text(j['id'] ?? '', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                                                      DataCell(Text(j['document_name'] ?? 'Doc', style: const TextStyle(fontWeight: FontWeight.w600))),
                                                      DataCell(Text(j['user_name'] ?? '-')),
                                                      DataCell(Text('${j['pages'] ?? 1} (${j['is_color'] == true ? 'Color' : 'BW'})')),
                                                      DataCell(Text(status, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: status == 'COMPLETED' ? AppTheme.success : AppTheme.danger))),
                                                      DataCell(Text(j['created_at']?.toString().substring(0, 16) ?? '', style: const TextStyle(fontSize: 11))),
                                                    ],
                                                  );
                                                }).toList(),
                                              ),
                                            ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
              ),

              const Divider(height: 24),

              // Action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                        label: const Text('Export Printer PDF'),
                        onPressed: _isExporting ? null : _exportPdf,
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.table_chart_outlined, size: 16),
                        label: const Text('Export Printer Excel'),
                        onPressed: _isExporting ? null : _exportExcel,
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF7C3AED),
                        ),
                        icon: const Icon(Icons.filter_alt_outlined, size: 16),
                        label: const Text('Filter Dashboard to this Printer'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onFilterToPrinter(widget.printerId);
                        },
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniStatCard(String label, String value, String subtitle, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textMuted)),
            ],
          ),
          const SizedBox(height: 6),
          Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 2),
          Text(subtitle, style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary), maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

