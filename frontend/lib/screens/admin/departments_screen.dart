import '../../widgets/admin/admin_table.dart';

import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../widgets/admin/admin_controls.dart';
import '../../widgets/ui_feedback.dart';
import '../../services/admin_api_service.dart';
import '../../widgets/admin/stat_card.dart';
import 'admin_shell.dart';
import 'department_detail_dialog.dart';

class DepartmentsScreen extends StatefulWidget {
  const DepartmentsScreen({super.key});

  @override
  State<DepartmentsScreen> createState() => _DepartmentsScreenState();
}

class _DepartmentsScreenState extends State<DepartmentsScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  List<Map<String, dynamic>> _departments = [];
  String _searchQuery = '';
  String _sortBy = 'name'; // 'name', 'pages', 'users', 'jobs'
  bool _sortAsc = true;

  @override
  void initState() {
    super.initState();
    _loadDepartments();
  }

  Future<void> _loadDepartments() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final items = await AdminApiService.getDepartments();
      if (mounted) {
        setState(() {
          _departments = items;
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

  Future<void> _showCreateDepartmentDialog() async {
    final codeCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String? formError;
    bool isSubmitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: const Text(
            'New Department',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (formError != null)
                  Container(
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.dangerSurface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      formError!,
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 12,
                      ),
                    ),
                  ),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Department Code (e.g. MECH, CSE)',
                    border: OutlineInputBorder(),
                  ),
                  textCapitalization: TextCapitalization.characters,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Department Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Description (Optional)',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (codeCtrl.text.trim().isEmpty ||
                          nameCtrl.text.trim().isEmpty) {
                        setDialogState(
                          () => formError = 'Code and name are required.',
                        );
                        return;
                      }
                      setDialogState(() {
                        isSubmitting = true;
                        formError = null;
                      });
                      try {
                        await AdminApiService.createDepartment(
                          code: codeCtrl.text.trim(),
                          name: nameCtrl.text.trim(),
                          description: descCtrl.text.trim(),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _loadDepartments();
                      } catch (e) {
                        setDialogState(() {
                          isSubmitting = false;
                          formError = e.toString().replaceFirst(
                            'Exception: ',
                            '',
                          );
                        });
                      }
                    },
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showEditDepartmentDialog(Map<String, dynamic> dept) async {
    final codeCtrl = TextEditingController(text: dept['code'] ?? '');
    final nameCtrl = TextEditingController(text: dept['name'] ?? '');
    final descCtrl = TextEditingController(text: dept['description'] ?? '');
    String? formError;
    bool isSubmitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: const Text(
            'Edit Department',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (formError != null)
                  Container(
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.dangerSurface,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      formError!,
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 12,
                      ),
                    ),
                  ),
                TextField(
                  controller: codeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Department Code',
                    border: OutlineInputBorder(),
                  ),
                  textCapitalization: TextCapitalization.characters,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Department Name',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Description (Optional)',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (codeCtrl.text.trim().isEmpty ||
                          nameCtrl.text.trim().isEmpty) {
                        setDialogState(
                          () => formError = 'Code and name are required.',
                        );
                        return;
                      }
                      setDialogState(() {
                        isSubmitting = true;
                        formError = null;
                      });
                      try {
                        await AdminApiService.updateDepartment(
                          id: dept['id'] as int,
                          code: codeCtrl.text.trim(),
                          name: nameCtrl.text.trim(),
                          description: descCtrl.text.trim(),
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        _loadDepartments();
                      } catch (e) {
                        setDialogState(() {
                          isSubmitting = false;
                          formError = e.toString().replaceFirst(
                            'Exception: ',
                            '',
                          );
                        });
                      }
                    },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteDepartment(Map<String, dynamic> dept) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        title: const Text(
          'Delete Department',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Are you sure you want to delete "${dept['name']} (${dept['code']})"?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await AdminApiService.deleteDepartment(dept['id'] as int);
        _loadDepartments();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    }
  }

  List<Map<String, dynamic>> _getFilteredAndSortedDepartments() {
    var list = _departments.where((d) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final name = (d['name'] ?? '').toString().toLowerCase();
      final code = (d['code'] ?? '').toString().toLowerCase();
      final desc = (d['description'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q) || desc.contains(q);
    }).toList();

    list.sort((a, b) {
      int cmp = 0;
      switch (_sortBy) {
        case 'pages':
          final pA = (a['pages_count'] as num?) ?? 0;
          final pB = (b['pages_count'] as num?) ?? 0;
          cmp = pA.compareTo(pB);
          break;
        case 'users':
          final uA = (a['users_count'] as num?) ?? 0;
          final uB = (b['users_count'] as num?) ?? 0;
          cmp = uA.compareTo(uB);
          break;
        case 'jobs':
          final jA = (a['jobs_count'] as num?) ?? 0;
          final jB = (b['jobs_count'] as num?) ?? 0;
          cmp = jA.compareTo(jB);
          break;
        case 'name':
        default:
          final nA = (a['name'] ?? '').toString();
          final nB = (b['name'] ?? '').toString();
          cmp = nA.compareTo(nB);
          break;
      }
      return _sortAsc ? cmp : -cmp;
    });

    return list;
  }

  Widget _buildKpiRibbon() {
    final totalDepts = _departments.length;
    final totalUsers = _departments.fold<int>(
      0,
      (sum, d) => sum + ((d['users_count'] as num?)?.toInt() ?? 0),
    );
    final totalPrinters = _departments.fold<int>(
      0,
      (sum, d) => sum + ((d['printers_count'] as num?)?.toInt() ?? 0),
    );
    final totalPages = _departments.fold<int>(
      0,
      (sum, d) => sum + ((d['pages_count'] as num?)?.toInt() ?? 0),
    );

    final cards = [
      StatCard(
        title: 'Departments',
        value: '$totalDepts',
        icon: Icons.business_rounded,
        iconColor: AppTheme.primary,
      ),
      StatCard(
        title: 'Users',
        value: '$totalUsers',
        icon: Icons.people_alt_rounded,
        iconColor: const Color(0xFF7C3AED),
      ),
      StatCard(
        title: 'Printers',
        value: '$totalPrinters',
        icon: Icons.print_rounded,
        iconColor: AppTheme.success,
      ),
      StatCard(
        title: 'Pages printed',
        value: '$totalPages',
        icon: Icons.receipt_long_rounded,
        iconColor: const Color(0xFFD97706),
      ),
    ];

    return AdminMetrics(children: cards);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _getFilteredAndSortedDepartments();

    return AdminShell(
      currentSection: AdminNavSection.departments,
      title: 'Departments',
      onRefresh: _loadDepartments,
      body: _isLoading
          ? const AdminContentSkeleton(showMetrics: false)
          : _errorMessage != null
          ? Center(
              child: Card(
                margin: const EdgeInsets.all(24),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: AppTheme.danger,
                        size: 48,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Unable to load departments',
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _loadDepartments,
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry'),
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
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _showCreateDepartmentDialog,
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('New Department'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  // KPI Ribbon
                  _buildKpiRibbon(),
                  const SizedBox(height: 24),

                  // Search & Filter Toolbar
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppTheme.adminBorder),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: AdminFieldRow(
                        children: [
                          SizedBox(
                            height: 40,
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: 'Search departments',
                                hintStyle: const TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.textMuted,
                                ),
                                prefixIcon: const Icon(Icons.search, size: 18),
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 0,
                                  horizontal: 12,
                                ),
                                filled: true,
                                fillColor: AppTheme.surfaceSubtle,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: AppTheme.adminBorder,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: const BorderSide(
                                    color: AppTheme.adminBorder,
                                  ),
                                ),
                              ),
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                            ),
                          ),
                          // Sort dropdown
                          SizedBox(
                            width: 180,
                            child: AdminSelect<String>(
                              value: _sortBy,
                              items: const [
                                DropdownMenuItem(
                                  value: 'name',
                                  child: Text('Sort by Name'),
                                ),
                                DropdownMenuItem(
                                  value: 'pages',
                                  child: Text('Sort by Pages'),
                                ),
                                DropdownMenuItem(
                                  value: 'users',
                                  child: Text('Sort by Users'),
                                ),
                                DropdownMenuItem(
                                  value: 'jobs',
                                  child: Text('Sort by Jobs'),
                                ),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    if (_sortBy == val) {
                                      _sortAsc = !_sortAsc;
                                    } else {
                                      _sortBy = val;
                                      _sortAsc = val == 'name';
                                    }
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Departments Table
                  Card(
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppTheme.adminBorder),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '${filtered.length} Departments Found',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              if (_searchQuery.isNotEmpty)
                                TextButton.icon(
                                  icon: const Icon(Icons.clear, size: 16),
                                  label: const Text('Clear Filter'),
                                  onPressed: () =>
                                      setState(() => _searchQuery = ''),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          if (filtered.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(40),
                              alignment: Alignment.center,
                              child: const Column(
                                children: [
                                  Icon(
                                    Icons.business_outlined,
                                    size: 48,
                                    color: AppTheme.textMuted,
                                  ),
                                  SizedBox(height: 12),
                                  Text(
                                    'No departments match your search query.',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            AdminTable(
                              table: DataTable(
                                headingRowColor: WidgetStateProperty.all(
                                  AppTheme.surfaceSubtle,
                                ),
                                columns: const [
                                  DataColumn(
                                    label: Text(
                                      'Department',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'Code',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    numeric: true,
                                    label: Text(
                                      'Users',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    numeric: true,
                                    label: Text(
                                      'Printers',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'Print Jobs',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    numeric: true,
                                    label: Text(
                                      'Pages',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  DataColumn(
                                    label: Text(
                                      'Action',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                                rows: filtered.map((d) {
                                  final deptId = d['id'] as int;
                                  final deptName = d['name'] ?? '';
                                  final deptCode = d['code'] ?? '';
                                  final desc = d['description'] as String?;

                                  return DataRow(
                                    cells: [
                                      DataCell(
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              deptName,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            if (desc != null && desc.isNotEmpty)
                                              Text(
                                                desc,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppTheme.textSecondary,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          deptCode,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.people_alt_outlined,
                                              size: 15,
                                              color: AppTheme.textSecondary,
                                            ),
                                            const SizedBox(width: 6),
                                            Text('${d['users_count'] ?? 0}'),
                                          ],
                                        ),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.print_outlined,
                                              size: 15,
                                              color: AppTheme.textSecondary,
                                            ),
                                            const SizedBox(width: 6),
                                            Text('${d['printers_count'] ?? 0}'),
                                          ],
                                        ),
                                      ),
                                      DataCell(
                                        InkWell(
                                          onTap: () =>
                                              DepartmentDetailDialog.show(
                                                context,
                                                deptId,
                                                deptName,
                                                initialTabIndex: 2,
                                              ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '${d['jobs_count'] ?? 0}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  color: AppTheme.primary,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              const Icon(
                                                Icons.open_in_new,
                                                size: 12,
                                                color: AppTheme.primary,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          '${d['pages_count'] ?? 0}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.primaryDark,
                                          ),
                                        ),
                                      ),
                                      DataCell(
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              icon: const Icon(
                                                Icons.history_rounded,
                                                size: 18,
                                                color: AppTheme.primary,
                                              ),
                                              tooltip:
                                                  'View Printing Activities',
                                              onPressed: () =>
                                                  DepartmentDetailDialog.show(
                                                    context,
                                                    deptId,
                                                    deptName,
                                                    initialTabIndex: 2,
                                                  ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.visibility_outlined,
                                                size: 18,
                                              ),
                                              tooltip: 'View Details',
                                              onPressed: () =>
                                                  DepartmentDetailDialog.show(
                                                    context,
                                                    deptId,
                                                    deptName,
                                                  ),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                              ),
                                              tooltip: 'Edit Department',
                                              onPressed: () =>
                                                  _showEditDepartmentDialog(d),
                                            ),
                                            IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: AppTheme.danger,
                                              ),
                                              tooltip: 'Delete Department',
                                              onPressed: () =>
                                                  _confirmDeleteDepartment(d),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                }).toList(),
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
