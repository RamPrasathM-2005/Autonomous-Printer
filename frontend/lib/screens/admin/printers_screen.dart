import '../../widgets/admin/admin_primitives.dart';
import '../../widgets/admin/admin_badge.dart';
import '../../widgets/admin/admin_toolbar.dart';
import '../../widgets/admin/admin_table.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/theme.dart';
import '../../services/api_error.dart';
import '../../config/messages.dart';
import '../../config/api_config.dart';
import '../../widgets/admin/admin_controls.dart';
import '../../widgets/ui_feedback.dart';
import '../../widgets/admin/admin_spinner.dart';
import '../../services/admin_api_service.dart';
import '../../widgets/admin/stat_card.dart';
import 'admin_shell.dart';

class PrintersScreen extends StatefulWidget {
  const PrintersScreen({super.key});

  @override
  State<PrintersScreen> createState() => _PrintersScreenState();
}

class _PrintersScreenState extends State<PrintersScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  Timer? _refreshTimer;
  bool _refreshInFlight = false;
  bool _hasLoaded = false;
  bool _refreshFailed = false;
  String? _error;

  List<dynamic> _printers = [];
  List<dynamic> _agents = [];
  List<dynamic> _departments = [];

  String _searchQuery = '';
  String _statusFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _loadData(silent: true),
    );
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (_refreshInFlight) return;
    _refreshInFlight = true;
    if (!silent) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }

    try {
      final results = await Future.wait([
        AdminApiService.getPrinters(),
        AdminApiService.getPrintAgents(),
        AdminApiService.getDepartments(),
      ]);

      if (mounted) {
        setState(() {
          _error = null;
          _refreshFailed = false;
          _hasLoaded = true;
          _printers = results[0];
          _agents = results[1];
          _departments = results[2];
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && silent && _hasLoaded) {
        // Keep the last known data on screen; flag the failed refresh inline.
        setState(() => _refreshFailed = true);
      } else if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
    _refreshInFlight = false;
  }

  /// Reason a printer is not ready, followed by current printer alerts.
  static String? _printerStatusNote(dynamic p) {
    final parts = <String>[
      ?AppMessages.printerReason(p['status_reason_code'] as String?),
      for (final alert in (p['printer_alerts'] as List?) ?? const [])
        AppMessages.printerAlert(alert.toString()),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static bool _printerAvailable(dynamic p) =>
      p['is_enabled'] != false &&
      p['is_active'] == true &&
      const {'READY', 'BUSY'}.contains(p['printer_state']);

  List<dynamic> get _filteredPrinters {
    return _printers.where((p) {
      final name = (p['display_name'] ?? '').toString().toLowerCase();
      final cupsName = (p['cups_printer_name'] ?? '').toString().toLowerCase();
      final location = (p['location'] ?? p['server_location'] ?? '')
          .toString()
          .toLowerCase();
      final dept = (p['department_name'] ?? '').toString().toLowerCase();
      final serverId = (p['server_id'] ?? '').toString().toLowerCase();

      final matchesSearch =
          _searchQuery.isEmpty ||
          name.contains(_searchQuery) ||
          cupsName.contains(_searchQuery) ||
          location.contains(_searchQuery) ||
          dept.contains(_searchQuery) ||
          serverId.contains(_searchQuery);

      final isActive = _printerAvailable(p);

      bool matchesStatus = true;
      if (_statusFilter == 'ACTIVE') {
        matchesStatus = isActive;
      } else if (_statusFilter == 'INACTIVE') {
        matchesStatus = !isActive;
      }

      return matchesSearch && matchesStatus;
    }).toList();
  }

  Future<void> _setPrinterEnabled(String printerId, bool enabled) async {
    try {
      await AdminApiService.updatePrinter(printerId, {'is_enabled': enabled});
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AdminToast(
            width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
            content: Text('Printer status updated successfully.'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AdminToast(
            width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
            content: Text(userError(e, fallback: 'Status could not be updated.')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    }
  }

  Future<void> _showRegisterPrinterDialog({
    Map<String, dynamic>? prefill,
  }) async {
    bool isSubmitting = false;
    final nameCtrl = TextEditingController(
      text: prefill?['display_name'] ?? '',
    );
    final cupsCtrl = TextEditingController(
      text: prefill?['cups_printer_name'] ?? '',
    );
    final locationCtrl = TextEditingController(
      text: prefill?['location'] ?? '',
    );
    String? selectedServerId =
        prefill?['server_id'] ??
        (_agents.isNotEmpty ? _agents.first['id'].toString() : null);
    int? selectedDeptId = prefill?['department_id'] as int?;
    bool isEnabled = true;

    if (selectedDeptId == null && selectedServerId != null) {
      final matchingAgent = _agents.firstWhere(
        (a) => a['id'].toString() == selectedServerId,
        orElse: () => null,
      );
      if (matchingAgent != null) {
        selectedDeptId = matchingAgent['department_id'] as int?;
      }
    }

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AdminDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(
            'Register printer',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AdminInput(
                    controller: cupsCtrl,
                    decoration: InputDecoration(
                      labelText: 'Queue name *',
                      hintText: 'e.g. Library_Printer',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AdminInput(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Display Name *',
                      hintText: 'e.g. HP LaserJet 400 (Unit 1)',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AdminSelect<String>(
                    value: selectedServerId,
                    decoration: InputDecoration(
                      labelText: 'Assigned Print Agent *',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: _agents.map((a) {
                      return DropdownMenuItem<String>(
                        value: a['id'].toString(),
                        child: Text('${a['name']} (${a['id']})'),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedServerId = val;
                          final matching = _agents.firstWhere(
                            (a) => a['id'].toString() == val,
                            orElse: () => null,
                          );
                          if (matching != null &&
                              matching['department_id'] != null) {
                            selectedDeptId = matching['department_id'] as int?;
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  AdminSelect<int?>(
                    value: selectedDeptId,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('General / All Campus'),
                      ),
                      ..._departments.map(
                        (d) => DropdownMenuItem<int?>(
                          value: d['id'] as int,
                          child: Text('${d['name']} (${d['code']})'),
                        ),
                      ),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedDeptId = val),
                  ),
                  const SizedBox(height: 14),
                  AdminInput(
                    controller: locationCtrl,
                    decoration: InputDecoration(
                      labelText: 'Location',
                      hintText: 'e.g. Lab Corner, Ground Floor',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AdminToggle(
                    dense: true,
                    title: const Text(
                      'Enabled',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),

                    value: isEnabled,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (v) => setDialogState(() => isEnabled = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting
                  ? null
                  : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (isSubmitting) return;
                      final cupsName = cupsCtrl.text.trim();
                      final dispName = nameCtrl.text.trim();

                      if (cupsName.isEmpty ||
                          dispName.isEmpty ||
                          selectedServerId == null) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          AdminToast(
                            width: MediaQuery.sizeOf(ctx).width >= 480
                                ? 420
                                : null,
                            content: Text(
                              'Please complete CUPS Name, Display Name, and Print Agent.',
                            ),
                          ),
                        );
                        return;
                      }

                      setDialogState(() => isSubmitting = true);
                      try {
                        await AdminApiService.createPrinter({
                          'cups_printer_name': cupsName,
                          'display_name': dispName,
                          'server_id': selectedServerId,
                          'department_id': selectedDeptId,
                          'location': locationCtrl.text.trim().isNotEmpty
                              ? locationCtrl.text.trim()
                              : null,
                          'is_enabled': isEnabled,
                          'is_active': false,
                          'device_uri': prefill?['device_uri'],
                          'ip_address': prefill?['ip_address'],
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => isSubmitting = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            AdminToast(
                              width: MediaQuery.sizeOf(ctx).width >= 480
                                  ? 420
                                  : null,
                              content: Text(userError(e, fallback: 'Request failed. Try again.')),
                              backgroundColor: AppTheme.danger,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (created == true) {
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AdminToast(
            width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
            content: Text('Printer mapped and activated successfully.'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
    }
  }

  Future<void> _showEditPrinterDialog(Map<String, dynamic> printer) async {
    bool isSubmitting = false;
    final nameCtrl = TextEditingController(text: printer['display_name'] ?? '');
    final locationCtrl = TextEditingController(text: printer['location'] ?? '');
    int? selectedDeptId = printer['department_id'] as int?;
    String selectedServerId =
        printer['server_id'] ?? (_agents.isNotEmpty ? _agents.first['id'] : '');
    bool isEnabled = printer['is_enabled'] != false;
    bool supportsColor = printer['supports_color'] != false;
    bool supportsDuplex = printer['supports_duplex'] != false;
    final uriCtrl = TextEditingController(text: printer['device_uri'] ?? '');

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AdminDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(
            'Edit ${printer['display_name']}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AdminInput(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Display Name',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdminSelect<String>(
                    value: selectedServerId,
                    decoration: InputDecoration(
                      labelText: 'Assigned Print Agent',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: _agents.map((a) {
                      return DropdownMenuItem<String>(
                        value: a['id'].toString(),
                        child: Text('${a['name']} (${a['id']})'),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedServerId = val);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  AdminSelect<int?>(
                    value: selectedDeptId,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('General / All Campus'),
                      ),
                      ..._departments.map(
                        (d) => DropdownMenuItem<int?>(
                          value: d['id'] as int,
                          child: Text('${d['name']} (${d['code']})'),
                        ),
                      ),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedDeptId = val),
                  ),
                  const SizedBox(height: 12),
                  AdminInput(
                    controller: locationCtrl,
                    decoration: InputDecoration(
                      labelText: 'Location / Notes',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdminInput(
                    controller: uriCtrl,
                    decoration: const InputDecoration(
                      labelText: 'CUPS device URI',
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdminToggle(
                    title: const Text(
                      'Printer Enabled',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    value: isEnabled,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (val) => setDialogState(() {
                      isEnabled = val;
                    }),
                  ),
                  AdminToggle(
                    title: const Text(
                      'Colour printer',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: const Text(
                      'Off for black and white printers',
                      style: TextStyle(fontSize: 12),
                    ),
                    value: supportsColor,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (val) =>
                        setDialogState(() => supportsColor = val),
                  ),
                  AdminToggle(
                    title: const Text(
                      'Double-sided',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    value: supportsDuplex,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (val) =>
                        setDialogState(() => supportsDuplex = val),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting
                  ? null
                  : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (isSubmitting) return;
                      setDialogState(() => isSubmitting = true);
                      try {
                        await AdminApiService.updatePrinter(
                          printer['id'].toString(),
                          {
                            'display_name': nameCtrl.text.trim(),
                            'location': locationCtrl.text.trim().isNotEmpty
                                ? locationCtrl.text.trim()
                                : null,
                            'server_id': selectedServerId,
                            'department_id': selectedDeptId ?? 0,
                            'is_enabled': isEnabled,
                            'supports_color': supportsColor,
                            'supports_duplex': supportsDuplex,
                            if (uriCtrl.text.trim() !=
                                (printer['device_uri'] ?? ''))
                              'device_uri': uriCtrl.text.trim(),
                          },
                        );
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => isSubmitting = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            AdminToast(
                              width: MediaQuery.sizeOf(ctx).width >= 480
                                  ? 420
                                  : null,
                              content: Text(userError(e, fallback: 'Request failed. Try again.')),
                              backgroundColor: AppTheme.danger,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (updated == true) _loadData();
  }

  Future<void> _deletePrinter(Map<String, dynamic> printer) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AdminDialog(
        title: const Text('Delete Printer Mapping'),
        content: Text('Remove "${printer['display_name']}" from Print Agent?'),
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
        await AdminApiService.deletePrinter(printer['id'].toString());
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            AdminToast(
              width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
              content: Text('Printer mapping deleted successfully.'),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            AdminToast(
              width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
              content: Text(userError(e, fallback: 'Delete failed. Try again.')),
              backgroundColor: AppTheme.danger,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      currentSection: AdminNavSection.printers,
      title: 'Printers',
      onRefresh: _loadData,
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const AdminContentSkeleton();
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48, color: AppTheme.danger),
            const SizedBox(height: 16),
            Text(
              _error!,
              style: const TextStyle(fontSize: 15, color: AppTheme.danger),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _loadData,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        if (_refreshFailed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: AdminAlert(
              child: Row(
                children: [
                  const Expanded(child: Text('Couldn\'t refresh printers.')),
                  TextButton(
                    onPressed: _loadData,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        // Tabs Header
        Container(
          width: double.infinity,
          color: Theme.of(context).cardColor,
          padding: adminPageInsets(context),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tabs = SizedBox(
                width: 270,
                child: AdminTabs(
                  controller: _tabController,
                  labels: [
                    'Printers (${_printers.length})',
                    'Agents (${_agents.length})',
                  ],
                ),
              );
              final button = ListenableBuilder(
                listenable: _tabController,
                builder: (context, _) {
                  final addAgent = _tabController.index == 1 || _agents.isEmpty;
                  return FilledButton.icon(
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(addAgent ? 'Add Agent' : 'Register Printer'),
                    onPressed: addAgent
                        ? _showAddAgentDialog
                        : () => _showRegisterPrinterDialog(),
                  );
                },
              );
              if (constraints.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [tabs, const SizedBox(height: 12), button],
                );
              }
              return Row(
                children: [
                  tabs,
                  const Spacer(),
                  const SizedBox(width: 16),
                  button,
                ],
              );
            },
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [_buildPrintersTab(), _buildAgentsTab()],
          ),
        ),
      ],
    );
  }

  Widget _buildPrintersTab() {
    final activeCount = _printers.where(_printerAvailable).length;
    return RefreshIndicator(
      onRefresh: _loadData,
      child: SingleChildScrollView(
        padding: adminPageInsets(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // KPI Summary Row
            AdminMetrics(
              children: [
                StatCard(
                  title: 'Total Registered',
                  value: '${_printers.length}',
                  icon: Icons.print_outlined,
                  iconColor: AppTheme.primary,
                  iconBgColor: AppTheme.primarySurface,
                ),
                StatCard(
                  title: 'Active Printers',
                  value: '$activeCount',
                  icon: Icons.check_circle_outline,
                  iconColor: AppTheme.success,
                  iconBgColor: AppTheme.success.withOpacity(0.12),
                ),
                StatCard(
                  title: 'Print Agents',
                  value: '${_agents.length}',
                  icon: Icons.developer_board_outlined,
                  iconColor: AppTheme.secondary,
                  iconBgColor: AppTheme.secondary.withOpacity(0.12),
                ),
                StatCard(
                  title: 'Departments',
                  value: '${_departments.length}',
                  icon: Icons.school_outlined,
                  iconColor: AppTheme.warning,
                  iconBgColor: AppTheme.warning.withOpacity(0.12),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Filter Bar
            Card(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              elevation: 0,
              color: Theme.of(context).cardColor,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: AdminToolbar(
                  activeFilterCount: _statusFilter == 'ALL' ? 0 : 1,
                  fields: [
                    AdminFilter(
                      width: 280,
                      grow: true,
                      child: AdminInput(
                        clearable: true,
                        decoration: InputDecoration(
                          hintText: 'Search printers...',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onChanged: (val) => setState(
                          () => _searchQuery = val.trim().toLowerCase(),
                        ),
                      ),
                    ),
                    AdminFilter(
                      width: 180,
                      child: AdminSelect<String>(
                        clearable: true,
                        clearValue: 'ALL',
                        value: _statusFilter,
                        items: const [
                          DropdownMenuItem(
                            value: 'ALL',
                            child: Text('All Statuses'),
                          ),
                          DropdownMenuItem(
                            value: 'ACTIVE',
                            child: Text('Active Only'),
                          ),
                          DropdownMenuItem(
                            value: 'INACTIVE',
                            child: Text('Inactive Only'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _statusFilter = val);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Printers Data Table
            Card(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              elevation: 0,
              color: Theme.of(context).cardColor,
              child: _buildPrintersTable(_filteredPrinters),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPrintersTable(List<dynamic> printers) {
    if (printers.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 40),
        alignment: Alignment.center,
        child: Text(
          _printers.isEmpty
              ? 'No registered printers.'
              : 'No printers match these filters.',
          style: const TextStyle(color: AppTheme.textMuted),
        ),
      );
    }

    return AdminTable(
      compactRows: true,
      table: DataTable(
        headingRowColor: WidgetStateProperty.all(AppTheme.adminTableHeader),
        columns: const [
          DataColumn(
            label: Text(
              'Printer Name',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'CUPS Queue',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'Assigned Print Agent',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'Department',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'Location',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'Status',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          DataColumn(
            label: Text(
              'Actions',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
        rows: printers.map((p) {
          final String pid = p['id'].toString();
          final bool isActive = _printerAvailable(p);
          final bool isEnabled = p['is_enabled'] != false;

          return DataRow(
            cells: [
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      p['display_name'] ?? 'Unnamed',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (p['model'] != null)
                      Text(
                        p['model'],
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textMuted,
                        ),
                      ),
                  ],
                ),
              ),
              DataCell(
                Text(
                  p['cups_printer_name'] ?? '-',
                  style: const TextStyle(fontFamily: AppTheme.userFont, fontFeatures: [FontFeature.tabularFigures()], fontSize: 12),
                ),
              ),
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      p['server_name'] ?? p['server_id'] ?? '-',
                      style: const TextStyle(fontSize: 12),
                    ),
                    Text(
                      p['server_status'] ?? '',
                      style: TextStyle(
                        fontSize: 10,
                        color: (p['server_status'] == 'ONLINE')
                            ? AppTheme.success
                            : AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              DataCell(
                Text(
                  p['department_name'] ?? 'All Campus',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              DataCell(
                Text(
                  p['location'] ?? p['server_location'] ?? '-',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              DataCell(
                Tooltip(
                  message: [
                    p['status_reason'],
                    p['mismatch_details'],
                    p['health_detail'],
                    p['last_heartbeat'],
                  ].whereType<String>().where((v) => v.isNotEmpty).join('\n'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AdminBadge(
                        isActive
                            ? 'Active'
                            : (!isEnabled
                                  ? 'Disabled'
                                  : p['test_status'] == 'PENDING'
                                  ? 'Validation pending'
                                  : p['printer_state'] ?? 'Unknown'),
                        tone: isActive
                            ? AdminTone.success
                            : (isEnabled
                                  ? AdminTone.warning
                                  : AdminTone.neutral),
                      ),
                      if (_printerStatusNote(p) case final String note)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 220),
                            child: Text(
                              note,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: isActive
                                    ? AppTheme.textMuted
                                    : AppTheme.warning,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              DataCell(
                AdminRowActions(
                  label: 'Actions for ${p['display_name'] ?? 'printer'}',
                  actions: [
                    AdminTableAction(
                      isEnabled ? 'Disable Printer' : 'Enable Printer',
                      Icons.power_settings_new,
                      () => _setPrinterEnabled(pid, !isEnabled),
                    ),
                    AdminTableAction(
                      'Printer Report',
                      Icons.assessment_outlined,
                      () => Navigator.of(context).pushNamed(
                        '/admin/reports',
                        arguments: {'printer_id': pid},
                      ),
                    ),
                    AdminTableAction(
                      'Edit Configuration',
                      Icons.edit_outlined,
                      () => _showEditPrinterDialog(p),
                    ),
                    AdminTableAction(
                      'Delete Mapping',
                      Icons.delete_outline,
                      () => _deletePrinter(p),
                      destructive: true,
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

  Widget _buildAgentsTab() {
    return SingleChildScrollView(
      padding: adminPageInsets(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            elevation: 0,
            color: Theme.of(context).cardColor,
            child: AdminTable(
              compactRows: true,
              table: DataTable(
                headingRowColor: WidgetStateProperty.all(
                  AppTheme.adminTableHeader,
                ),
                columns: const [
                  DataColumn(
                    label: Text(
                      'Agent ID',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    label: Text(
                      'Name & Department',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    label: Text(
                      'Static IP Address',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    label: Text(
                      'Status',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    numeric: true,
                    label: Text(
                      'Printers',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    label: Text(
                      'Last Heartbeat',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  DataColumn(
                    label: Text(
                      'Actions',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
                rows: _agents.map((a) {
                  final isOnline =
                      (a['status'] ?? '').toString().toUpperCase() == 'ONLINE';
                  final deptName = a['department_name'] ?? 'General Campus';
                  return DataRow(
                    cells: [
                      DataCell(
                        Text(
                          a['id'] ?? '',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      DataCell(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              a['name'] ?? '',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              deptName,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DataCell(
                        Text(
                          '${a['ip_address'] ?? a['hostname'] ?? 'Unknown'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      DataCell(
                        AdminBadge(
                          a['is_enabled'] == false
                              ? 'Disabled'
                              : isOnline
                              ? 'Online'
                              : 'Offline',
                          tone: isOnline
                              ? AdminTone.success
                              : AdminTone.neutral,
                        ),
                      ),
                      DataCell(Text('${a['printer_count'] ?? 0}')),
                      DataCell(
                        Text(
                          a['last_heartbeat'] ?? 'Never',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      DataCell(
                        AdminRowActions(
                          label: 'Actions for ${a['name'] ?? 'agent'}',
                          actions: [
                            AdminTableAction(
                              'Find Printers',
                              Icons.print_outlined,
                              () => _showAgentCupsPrintersDialog(a),
                            ),
                            AdminTableAction(
                              'Edit Agent',
                              Icons.edit_outlined,
                              () => _showEditAgentDialog(a),
                            ),
                            AdminTableAction(
                              'Rotate token',
                              Icons.key,
                              () => _rotateAgent(a),
                            ),
                            AdminTableAction(
                              a['is_enabled'] == false
                                  ? 'Enable agent'
                                  : 'Disable agent',
                              Icons.power_settings_new,
                              () async {
                                final enable = a['is_enabled'] == false;
                                try {
                                  await AdminApiService.updatePrintAgent(
                                    a['id'].toString(),
                                    {
                                      'is_enabled': enable,
                                      'status': enable ? 'OFFLINE' : 'DISABLED',
                                    },
                                  );
                                  await _loadData();
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(userError(e, fallback: 'Update failed. Try again.')),
                                      ),
                                    );
                                  }
                                }
                              },
                            ),
                            AdminTableAction(
                              'Delete Agent',
                              Icons.delete_outline,
                              () => _deleteAgent(a),
                              destructive: true,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddAgentDialog() async {
    bool isSubmitting = false;
    final nameCtrl = TextEditingController();
    final ipCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    int? selectedDeptId = _departments.isNotEmpty
        ? _departments.first['id'] as int?
        : null;

    final createdAgent = await showDialog<Map<String, dynamic>?>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AdminDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(
            'Add Print Agent',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AdminSelect<int?>(
                    value: selectedDeptId,
                    decoration: InputDecoration(
                      labelText: 'Department *',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Campus / General'),
                      ),
                      ..._departments.map(
                        (d) => DropdownMenuItem<int?>(
                          value: d['id'] as int,
                          child: Text('${d['name']} (${d['code']})'),
                        ),
                      ),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedDeptId = val),
                  ),
                  const SizedBox(height: 14),
                  AdminInput(
                    controller: ipCtrl,
                    decoration: InputDecoration(
                      labelText: 'Raspberry Pi IP address (optional)',
                      hintText: 'e.g. 172.17.3.6',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AdminInput(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Print Agent Name *',
                      hintText: 'e.g. CSE Department Print Station',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  AdminInput(
                    controller: descCtrl,
                    decoration: InputDecoration(
                      labelText: 'Description / Location (Optional)',
                      hintText: 'e.g. Ground Floor, CSE Lab 1',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx, null),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (isSubmitting) return;
                      final name = nameCtrl.text.trim();
                      final ip = ipCtrl.text.trim();
                      if (name.isEmpty) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          AdminToast(
                            width: MediaQuery.sizeOf(ctx).width >= 480
                                ? 420
                                : null,
                            content: Text('Enter the print agent name.'),
                          ),
                        );
                        return;
                      }
                      setDialogState(() => isSubmitting = true);
                      try {
                        final result = await AdminApiService.createPrintAgent({
                          'name': name,
                          'department_id': selectedDeptId,
                          'ip_address': ip.isEmpty ? null : ip,
                          'location': descCtrl.text.trim().isNotEmpty
                              ? descCtrl.text.trim()
                              : null,
                        });
                        if (ctx.mounted) Navigator.pop(ctx, result);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => isSubmitting = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            AdminToast(
                              width: MediaQuery.sizeOf(ctx).width >= 480
                                  ? 420
                                  : null,
                              content: Text(userError(e, fallback: 'Request failed. Try again.')),
                              backgroundColor: AppTheme.danger,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Add Agent'),
            ),
          ],
        ),
      ),
    );

    if (createdAgent != null) {
      await _loadData();
      if (mounted) {
        if (createdAgent['token'] != null) await _showPairing(createdAgent);
      }
    }
  }

  Future<void> _showPairing(Map<String, dynamic> agent) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AdminDialog(
      title: const Text('Print agent credentials'),
      content: SelectableText(
        'Save these settings in the Pi .env file and restart print-agent. This token is shown once.\n\n'
        'AGENT_ID=${agent['id']}\nBACKEND_URL=${ApiConfig.backendUrl}/api\nAGENT_TOKEN=${agent['token']}',
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(
              ClipboardData(
                text:
                    'AGENT_ID=${agent['id']}\nBACKEND_URL=${ApiConfig.backendUrl}/api\nAGENT_TOKEN=${agent['token']}',
              ),
            );
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Copied')));
          },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Done'),
        ),
      ],
    ),
  );

  Future<void> _rotateAgent(Map<String, dynamic> agent) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AdminDialog(
        title: Text('Rotate token for ${agent['name']}?'),
        content: const Text('The current Pi token will stop working.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rotate token'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final credentials = await AdminApiService.rotateAgentToken(
        agent['id'].toString(),
      );
      if (mounted) await _showPairing(credentials);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(userError(e, fallback: 'Token could not be rotated.'))));
      }
    }
  }

  Future<void> _showAgentCupsPrintersDialog(Map<String, dynamic> agent) async {
    final agentId = agent['id'].toString();
    final agentName = agent['name'] ?? agentId;
    final agentAddress = agent['ip_address'] ?? agent['hostname'];
    final deptId = agent['department_id'] as int?;

    List<dynamic> cupsPrinters = [];
    bool isLoadingCups = true;
    String? cupsError;
    Timer? dialogTimer;
    bool fetching = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> refreshPrinters() async {
            if (fetching) return;
            fetching = true;
            await AdminApiService.getAgentCupsPrinters(agentId)
                .then((data) {
                  if (ctx.mounted) {
                    setDialogState(() {
                      cupsPrinters = data;
                      isLoadingCups = false;
                      cupsError = null;
                    });
                  }
                })
                .catchError((err) {
                  if (ctx.mounted) {
                    setDialogState(() {
                      isLoadingCups = false;
                      cupsError = err.toString().replaceAll('Exception: ', '');
                    });
                  }
                });
            fetching = false;
          }

          dialogTimer ??= Timer.periodic(const Duration(seconds: 10), (_) {
            if (ctx.mounted) refreshPrinters();
          });
          if (isLoadingCups) refreshPrinters();

          return AdminDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.primarySurface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.print_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$agentName / Available Printers',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      if (agentAddress != null)
                        Text(
                          agentAddress.toString(),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, size: 20),
                  tooltip: 'Refresh printer list',
                  onPressed: () {
                    setDialogState(() {
                      isLoadingCups = true;
                      cupsError = null;
                    });
                  },
                ),
              ],
            ),
            content: SizedBox(
              width: 580,
              height: 380,
              child: isLoadingCups
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const AdminSpinner(),
                          const SizedBox(height: 16),
                          const Text(
                            'Loading reported printers...',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  : (cupsError != null
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  size: 40,
                                  color: AppTheme.danger,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  cupsError!,
                                  style: const TextStyle(
                                    color: AppTheme.danger,
                                    fontSize: 13,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  icon: const Icon(Icons.refresh, size: 16),
                                  label: const Text('Try Again'),
                                  onPressed: () => setDialogState(() {
                                    isLoadingCups = true;
                                    cupsError = null;
                                  }),
                                ),
                              ],
                            ),
                          )
                        : (cupsPrinters.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.devices_other_outlined,
                                        size: 40,
                                        color: AppTheme.textMuted,
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        agent['last_heartbeat'] == null
                                            ? 'Waiting for the first station heartbeat.'
                                            : 'No printers reported.',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      FilledButton.tonalIcon(
                                        icon: const Icon(Icons.add, size: 16),
                                        label: const Text(
                                          'Add printer manually',
                                        ),
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          _showRegisterPrinterDialog(
                                            prefill: {
                                              'server_id': agentId,
                                              'department_id': deptId,
                                            },
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                )
                              : ListView.separated(
                                  itemCount: cupsPrinters.length,
                                  separatorBuilder: (context, index) =>
                                      const Divider(height: 1),
                                  itemBuilder: (ctx, i) {
                                    final p = cupsPrinters[i];
                                    final cupsName =
                                        p['cups_printer_name'] ?? '';
                                    final dispName =
                                        p['display_name'] ??
                                        cupsName.replaceAll('_', ' ');
                                    final isMapped = p['is_mapped'] == true;
                                    final stateStr = (p['status'] ?? 'READY')
                                        .toString()
                                        .toUpperCase();

                                    return ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                      leading: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: isMapped
                                              ? AppTheme.success.withOpacity(
                                                  0.12,
                                                )
                                              : AppTheme.primarySurface,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.print,
                                          color: isMapped
                                              ? AppTheme.success
                                              : AppTheme.primary,
                                          size: 20,
                                        ),
                                      ),
                                      title: Text(
                                        dispName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${p['ip_address'] ?? cupsName} · $stateStr',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                      trailing: isMapped
                                          ? Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 4,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: AppTheme.success
                                                    .withOpacity(0.12),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.check,
                                                    size: 14,
                                                    color: AppTheme.success,
                                                  ),
                                                  SizedBox(width: 4),
                                                  Text(
                                                    'Mapped',
                                                    style: TextStyle(
                                                      color: AppTheme.success,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            )
                                          : FilledButton.icon(
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    AppTheme.primary,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                textStyle: const TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.add,
                                                size: 14,
                                              ),
                                              label: const Text('Add Printer'),
                                              onPressed: () async {
                                                try {
                                                  await AdminApiService.createPrinter(
                                                    {
                                                      'cups_printer_name':
                                                          cupsName,
                                                      'display_name': dispName,
                                                      'server_id': agentId,
                                                      'department_id': deptId,
                                                      'is_enabled': true,
                                                      'is_active': false,
                                                      'device_uri':
                                                          p['device_uri'],
                                                      'ip_address':
                                                          p['ip_address'],
                                                      'protocol':
                                                          (p['device_uri'] ??
                                                                  '')
                                                              .toString()
                                                              .startsWith('ipp')
                                                          ? 'IPP'
                                                          : 'Socket',
                                                    },
                                                  );
                                                  setDialogState(() {
                                                    p['is_mapped'] = true;
                                                  });
                                                  await _loadData();
                                                  if (ctx.mounted) {
                                                    ScaffoldMessenger.of(
                                                      ctx,
                                                    ).showSnackBar(
                                                      AdminToast(
                                                        width:
                                                            MediaQuery.sizeOf(
                                                                  ctx,
                                                                ).width >=
                                                                480
                                                            ? 420
                                                            : null,
                                                        content: Text(
                                                          'Printer "$dispName" mapped. Waiting for station confirmation.',
                                                        ),
                                                        backgroundColor:
                                                            AppTheme.success,
                                                      ),
                                                    );
                                                  }
                                                } catch (e) {
                                                  if (ctx.mounted) {
                                                    ScaffoldMessenger.of(
                                                      ctx,
                                                    ).showSnackBar(
                                                      AdminToast(
                                                        width:
                                                            MediaQuery.sizeOf(
                                                                  ctx,
                                                                ).width >=
                                                                480
                                                            ? 420
                                                            : null,
                                                        content: Text(
                                                          userError(e, fallback: 'Printer could not be mapped.'),
                                                        ),
                                                        backgroundColor:
                                                            AppTheme.danger,
                                                      ),
                                                    );
                                                  }
                                                }
                                              },
                                            ),
                                    );
                                  },
                                ))),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    dialogTimer?.cancel();
  }

  Future<void> _showEditAgentDialog(Map<String, dynamic> agent) async {
    bool isSubmitting = false;
    final nameCtrl = TextEditingController(text: agent['name'] ?? '');
    final ipCtrl = TextEditingController(text: agent['ip_address'] ?? '');
    final locCtrl = TextEditingController(text: agent['location'] ?? '');
    int? selectedDeptId = agent['department_id'] as int?;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AdminDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(
            'Edit ${agent['name']}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AdminSelect<int?>(
                    value: selectedDeptId,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('All Campus / General'),
                      ),
                      ..._departments.map(
                        (d) => DropdownMenuItem<int?>(
                          value: d['id'] as int,
                          child: Text('${d['name']} (${d['code']})'),
                        ),
                      ),
                    ],
                    onChanged: (val) =>
                        setDialogState(() => selectedDeptId = val),
                  ),
                  const SizedBox(height: 12),
                  AdminInput(
                    controller: ipCtrl,
                    decoration: InputDecoration(
                      labelText: 'Static IP Address',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdminInput(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Print Agent Name',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  AdminInput(
                    controller: locCtrl,
                    decoration: InputDecoration(
                      labelText: 'Location / Notes',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      if (isSubmitting) return;
                      setDialogState(() => isSubmitting = true);
                      try {
                        await AdminApiService.updatePrintAgent(
                          agent['id'].toString(),
                          {
                            'name': nameCtrl.text.trim(),
                            'ip_address': ipCtrl.text.trim().isNotEmpty
                                ? ipCtrl.text.trim()
                                : null,
                            'department_id': selectedDeptId ?? 0,
                            'location': locCtrl.text.trim().isNotEmpty
                                ? locCtrl.text.trim()
                                : null,
                          },
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        if (!ctx.mounted) return;
                        setDialogState(() => isSubmitting = false);
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            AdminToast(
                              width: MediaQuery.sizeOf(ctx).width >= 480
                                  ? 420
                                  : null,
                              content: Text(userError(e, fallback: 'Request failed. Try again.')),
                              backgroundColor: AppTheme.danger,
                            ),
                          );
                        }
                      }
                    },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (updated == true) _loadData();
  }

  Future<void> _deleteAgent(Map<String, dynamic> agent) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AdminDialog(
        title: const Text('Delete Print Agent'),
        content: Text(
          'Delete "${agent['name']}"? Its mapped printers are removed too.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await AdminApiService.deletePrintAgent(agent['id'].toString());
        await _loadData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            AdminToast(
              width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
              content: Text('Print Agent deleted successfully.'),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            AdminToast(
              width: MediaQuery.sizeOf(context).width >= 480 ? 420 : null,
              content: Text(userError(e, fallback: 'Delete failed. Try again.')),
              backgroundColor: AppTheme.danger,
            ),
          );
        }
      }
    }
  }
}
