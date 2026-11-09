import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../config/theme.dart';
import '../../widgets/ui_feedback.dart';
import '../../services/admin_api_service.dart';
import '../../services/api_error.dart';
import '../../utils/download_helper.dart';
import '../../widgets/admin/stat_card.dart';
import 'admin_shell.dart';

class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});

  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  bool _isLoading = true;
  String? _error;
  List<dynamic> _users = [];
  List<dynamic> _departments = [];

  int _currentPage = 1;
  int _totalPages = 1;
  int _totalUsers = 0;
  final int _limit = 15;

  String _searchQuery = '';
  int? _selectedDeptId;
  String? _selectedRole;
  bool? _selectedIsActive;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    try {
      final depts = await AdminApiService.getDepartments();
      if (mounted) {
        setState(() {
          _departments = depts;
        });
      }
    } catch (_) {}
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final res = await AdminApiService.getUsers(
        page: _currentPage,
        limit: _limit,
        search: _searchQuery.isNotEmpty ? _searchQuery : null,
        departmentId: _selectedDeptId,
        role: _selectedRole,
        isActive: _selectedIsActive,
      );

      if (mounted) {
        setState(() {
          _users = res['users'] as List<dynamic>? ?? [];
          _totalUsers = res['total'] as int? ?? 0;
          _totalPages = res['total_pages'] as int? ?? 1;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = userError(e, fallback: 'Unable to load users. Please retry.');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _showEditUserDialog(Map<String, dynamic> user) async {
    final nameCtrl = TextEditingController(text: user['full_name'] ?? '');
    final emailCtrl = TextEditingController(text: user['email'] ?? '');
    final rollCtrl = TextEditingController(text: user['roll_number'] ?? '');
    final passwordCtrl = TextEditingController();
    int? selectedDept = user['department_id'] as int?;
    String selectedRole = user['role'] ?? 'USER';
    bool isActive = user['is_active'] == true;
    String? dialogError;

    final updated = await showDialog<bool>(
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
                child: const Icon(Icons.person_outline, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              const Text('Manage User Account', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (dialogError != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.dangerSurface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.dangerBorder),
                      ),
                      child: Text(dialogError!, style: const TextStyle(color: AppTheme.danger, fontSize: 13)),
                    ),
                  ],
                  TextField(
                    controller: rollCtrl,
                    decoration: InputDecoration(
                      labelText: 'Roll Number / ID',
                      prefixIcon: const Icon(Icons.numbers_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Full Name',
                      prefixIcon: const Icon(Icons.badge_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email Address',
                      prefixIcon: const Icon(Icons.email_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<int?>(
                    isExpanded: true,
                    menuMaxHeight: 300,
                    dropdownColor: AppTheme.surfaceWhite,
                    value: selectedDept,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      prefixIcon: const Icon(Icons.business_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Unassigned'),
                      ),
                      ..._departments.map((d) => DropdownMenuItem<int?>(
                            value: d['id'] as int,
                            child: Text('${d['name']} (${d['code']})'),
                          )),
                    ],
                    onChanged: (val) {
                      setDialogState(() => selectedDept = val);
                    },
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    menuMaxHeight: 300,
                    dropdownColor: AppTheme.surfaceWhite,
                    value: selectedRole,
                    decoration: InputDecoration(
                      labelText: 'System Role',
                      prefixIcon: const Icon(Icons.security_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'USER', child: Text('Standard User / Student')),
                      DropdownMenuItem(value: 'ADMIN', child: Text('Administrator')),
                      DropdownMenuItem(value: 'SUPER_ADMIN', child: Text('Super Admin')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedRole = val);
                    },
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: passwordCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: 'Reset Password (leave blank to keep current)',
                      prefixIcon: const Icon(Icons.lock_reset_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    title: const Text('Account Active', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: const Text('Allow user to log in and create print orders', style: TextStyle(fontSize: 12)),
                    value: isActive,
                    activeColor: AppTheme.primary,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (val) {
                      setDialogState(() => isActive = val);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () async {
                final cleanEmail = emailCtrl.text.trim();
                final cleanName = nameCtrl.text.trim();
                if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
                  setDialogState(() => dialogError = 'Valid email address is required.');
                  return;
                }
                if (cleanName.isEmpty) {
                  setDialogState(() => dialogError = 'Full name is required.');
                  return;
                }

                try {
                  final updatePayload = <String, dynamic>{
                    'full_name': cleanName,
                    'email': cleanEmail,
                    'roll_number': rollCtrl.text.trim().isEmpty ? null : rollCtrl.text.trim(),
                    'department_id': selectedDept ?? 0,
                    'role': selectedRole,
                    'is_active': isActive,
                  };
                  if (passwordCtrl.text.trim().isNotEmpty) {
                    updatePayload['password'] = passwordCtrl.text.trim();
                  }

                  await AdminApiService.updateUser(user['id'] as int, updatePayload);
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                } catch (e) {
                  setDialogState(() {
                    dialogError = e.toString().replaceAll('Exception: ', '');
                  });
                }
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );

    if (updated == true) {
      _loadUsers();
    }
  }

  Future<void> _showAddUserDialog() async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final rollCtrl = TextEditingController();
    int? selectedDept;
    String selectedRole = 'USER';
    bool isActive = true;
    String? formError;
    bool isSubmitting = false;

    final created = await showDialog<bool>(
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
                child: const Icon(Icons.person_add_outlined, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              const Text('Add User Account', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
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
                      child: Text(formError!, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
                    ),
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Full Name',
                      prefixIcon: const Icon(Icons.badge_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: emailCtrl,
                    decoration: InputDecoration(
                      labelText: 'Email Address',
                      prefixIcon: const Icon(Icons.email_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: rollCtrl,
                    decoration: InputDecoration(
                      labelText: 'Roll Number / Staff ID (Optional)',
                      prefixIcon: const Icon(Icons.numbers_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<int?>(
                    isExpanded: true,
                    menuMaxHeight: 300,
                    dropdownColor: AppTheme.surfaceWhite,
                    value: selectedDept,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      prefixIcon: const Icon(Icons.business_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Unassigned'),
                      ),
                      ..._departments.map((d) => DropdownMenuItem<int?>(
                            value: d['id'] as int,
                            child: Text('${d['name']} (${d['code']})'),
                          )),
                    ],
                    onChanged: (val) {
                      setDialogState(() => selectedDept = val);
                    },
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    menuMaxHeight: 300,
                    dropdownColor: AppTheme.surfaceWhite,
                    value: selectedRole,
                    decoration: InputDecoration(
                      labelText: 'System Role',
                      prefixIcon: const Icon(Icons.security_outlined, size: 20),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'USER', child: Text('Standard User / Student')),
                      DropdownMenuItem(value: 'ADMIN', child: Text('Administrator')),
                      DropdownMenuItem(value: 'SUPER_ADMIN', child: Text('Super Admin')),
                    ],
                    onChanged: (val) {
                      if (val != null) setDialogState(() => selectedRole = val);
                    },
                  ),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    title: const Text('Account Active', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: const Text('Allow user to log in and print', style: TextStyle(fontSize: 12)),
                    value: isActive,
                    activeColor: AppTheme.primary,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (val) {
                      setDialogState(() => isActive = val);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      final name = nameCtrl.text.trim();
                      final email = emailCtrl.text.trim();
                      if (name.isEmpty) {
                        setDialogState(() => formError = 'Full name is required.');
                        return;
                      }
                      if (email.isEmpty || !email.contains('@')) {
                        setDialogState(() => formError = 'A valid email address is required.');
                        return;
                      }

                      setDialogState(() {
                        isSubmitting = true;
                        formError = null;
                      });

                      try {
                        await AdminApiService.createUser({
                          'full_name': name,
                          'email': email,
                          'roll_number': rollCtrl.text.trim().isNotEmpty ? rollCtrl.text.trim() : null,
                          'department_id': selectedDept,
                          'role': selectedRole,
                          'is_active': isActive,
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } catch (e) {
                        setDialogState(() {
                          isSubmitting = false;
                          formError = e.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: isSubmitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Text('Create User'),
            ),
          ],
        ),
      ),
    );

    if (created == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('User account created successfully.'), backgroundColor: AppTheme.success),
        );
      }
      _loadUsers();
    }
  }

  Future<void> _confirmDeleteUser(Map<String, dynamic> user) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Delete User', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        content: Text('Delete user ${user['full_name'] ?? user['email']}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.danger,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await AdminApiService.deleteUser(user['id'] as int);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('User deleted successfully.'), backgroundColor: AppTheme.success),
          );
          _loadUsers();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: ${e.toString().replaceFirst("Exception: ", "")}'), backgroundColor: AppTheme.danger),
          );
        }
      }
    }
  }

  Future<void> _toggleUserStatus(Map<String, dynamic> user, bool makeActive) async {
    final actionLabel = makeActive ? 'Reactivate' : 'Deactivate';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('$actionLabel Account', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        content: Text('$actionLabel user ${user['full_name'] ?? user['email']}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: makeActive ? AppTheme.success : AppTheme.warning,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await AdminApiService.toggleUserStatus(user['id'] as int, makeActive);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Account ${makeActive ? "reactivated" : "deactivated"} successfully.'),
              backgroundColor: makeActive ? AppTheme.success : AppTheme.warning,
            ),
          );
          _loadUsers();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: ${e.toString().replaceFirst("Exception: ", "")}'), backgroundColor: AppTheme.danger),
          );
        }
      }
    }
  }

  Future<void> _downloadTemplate() async {
    try {
      final bytes = await AdminApiService.downloadRosterTemplate();
      await downloadFile(bytes, 'student_roster_template.xlsx');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Roster template (.xlsx) downloaded successfully!'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to download template: $e'), backgroundColor: AppTheme.danger),
        );
      }
    }
  }

  Future<void> _showImportRosterDialog() async {
    String? pickedFileName;
    Uint8List? pickedFileBytes;
    bool isImporting = false;
    Map<String, dynamic>? importResult;
    String? importError;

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
                child: const Icon(Icons.upload_file_rounded, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              const Text('Import Student & Staff Roster', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Upload an Excel (.xlsx) or CSV (.csv) roster with headers: Roll Number, Full Name, Email, Phone, Department Code, Role.',
                  style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 16),
                if (importResult != null) ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppTheme.success.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.success.withOpacity(0.3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: const [
                            Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 20),
                            SizedBox(width: 8),
                            Text('Roster Import Completed', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.success)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text('• Total Rows Processed: ${importResult!['total_rows']}', style: const TextStyle(fontSize: 13)),
                        Text('• New Accounts Created: ${importResult!['created']}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        Text('• Existing Accounts Updated: ${importResult!['updated']}', style: const TextStyle(fontSize: 13)),
                        if ((importResult!['failed'] as num? ?? 0) > 0)
                          Text('• Failed / Skipped Rows: ${importResult!['failed']}', style: const TextStyle(fontSize: 13, color: AppTheme.danger)),
                      ],
                    ),
                  ),
                ] else ...[
                  InkWell(
                    onTap: isImporting
                        ? null
                        : () async {
                            try {
                              final List<PlatformFile> files = await FilePicker.pickFiles(
                                type: FileType.custom,
                                allowedExtensions: ['xlsx', 'xls', 'csv'],
                              );
                              if (files.isNotEmpty) {
                                final file = files.first;
                                final bytes = await file.readAsBytes();
                                setDialogState(() {
                                  pickedFileName = file.name;
                                  pickedFileBytes = bytes;
                                  importError = null;
                                });
                              }
                            } catch (e) {
                              setDialogState(() {
                                importError = 'Failed to select file: $e';
                              });
                            }
                          },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceSubtle,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: pickedFileName != null ? AppTheme.primary : AppTheme.border,
                          width: pickedFileName != null ? 1.5 : 1,
                        ),
                      ),
                      child: Center(
                        child: Column(
                          children: [
                            Icon(
                              pickedFileName != null ? Icons.description_rounded : Icons.cloud_upload_outlined,
                              size: 40,
                              color: pickedFileName != null ? AppTheme.primary : AppTheme.textMuted,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              pickedFileName ?? 'Click to select .xlsx or .csv roster file',
                              style: TextStyle(
                                fontWeight: pickedFileName != null ? FontWeight.bold : FontWeight.w500,
                                fontSize: 14,
                                color: pickedFileName != null ? AppTheme.primary : AppTheme.textPrimary,
                              ),
                            ),
                            if (pickedFileBytes != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 4.0),
                                child: Text('${(pickedFileBytes!.lengthInBytes / 1024).toStringAsFixed(1)} KB',
                                    style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _downloadTemplate();
                        },
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Download Sample Template (.xlsx)', style: TextStyle(fontSize: 12)),
                      ),
                      if (pickedFileName != null)
                        TextButton(
                          onPressed: () => setDialogState(() {
                            pickedFileName = null;
                            pickedFileBytes = null;
                          }),
                          child: const Text('Clear File', style: TextStyle(color: AppTheme.danger, fontSize: 12)),
                        ),
                    ],
                  ),
                  if (importError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(importError!, style: const TextStyle(color: AppTheme.danger, fontSize: 12)),
                    ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(importResult != null ? 'Done' : 'Cancel'),
            ),
            if (importResult == null)
              FilledButton.icon(
                onPressed: (pickedFileBytes == null || isImporting)
                    ? null
                    : () async {
                        setDialogState(() {
                          isImporting = true;
                          importError = null;
                        });
                        try {
                          final res = await AdminApiService.importUserRoster(pickedFileBytes!, pickedFileName!);
                          setDialogState(() {
                            isImporting = false;
                            importResult = res;
                          });
                          _loadUsers();
                        } catch (e) {
                          setDialogState(() {
                            isImporting = false;
                            importError = e.toString().replaceAll('Exception: ', '');
                          });
                        }
                      },
                icon: isImporting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.file_upload_outlined, size: 16),
                label: Text(isImporting ? 'Importing Roster...' : 'Upload & Ingest Roster'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AdminShell(
      currentSection: AdminNavSection.users,
      title: 'Users & Directory',
      onRefresh: _loadUsers,
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    final activeCount = _users.where((u) => u['is_active'] == true).length;
    final totalPagesSum = _users.fold<int>(0, (sum, u) => sum + ((u['total_pages'] as num?)?.toInt() ?? 0));
    final totalSpentSum = _users.fold<double>(0.0, (sum, u) => sum + ((u['total_spent'] as num?)?.toDouble() ?? 0.0));

    return RefreshIndicator(
      onRefresh: _loadUsers,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // KPI Summary Row
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 900;
                return GridView(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: constraints.maxWidth < 420 ? 1 : isNarrow ? 2 : 4,
                    mainAxisExtent: 160,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  shrinkWrap: true,
                  physics: const NeverScrollableCardImpossiblePhysics(),
                  children: [
                    StatCard(
                      title: 'Total Users',
                      value: '$_totalUsers',
                      icon: Icons.people_outline_rounded,
                      iconColor: AppTheme.primary,
                      subtitle: 'Registered Accounts',
                    ),
                    StatCard(
                      title: 'Active Accounts',
                      value: '$activeCount',
                      icon: Icons.how_to_reg_outlined,
                      iconColor: AppTheme.success,
                      subtitle: 'Permitted to Print',
                    ),
                    StatCard(
                      title: 'Pages Printed',
                      value: '$totalPagesSum',
                      icon: Icons.description_outlined,
                      iconColor: const Color(0xFF0284C7),
                      subtitle: 'Across Loaded Users',
                    ),
                    StatCard(
                      title: 'Total Spending',
                      value: '₹${totalSpentSum.toStringAsFixed(2)}',
                      icon: Icons.account_balance_wallet_outlined,
                      iconColor: const Color(0xFFF59E0B),
                      subtitle: 'Volume Value',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),

            // Toolbar
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppTheme.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Search box
                    SizedBox(
                      width: 280,
                      child: TextField(
                        onChanged: (val) {
                          _searchQuery = val.trim();
                          _currentPage = 1;
                          _loadUsers();
                        },
                        decoration: InputDecoration(
                          hintText: 'Search roll no, name, email...',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                    ),

                    // Department Filter
                    Container(
                      width: 220,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int?>(
                                  isExpanded: true,
                          menuMaxHeight: 300,
                          borderRadius: BorderRadius.circular(10),
                          dropdownColor: AppTheme.surfaceWhite,
                          value: _selectedDeptId,
                          isDense: true,
                          style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                          items: [
                            const DropdownMenuItem<int?>(value: null, child: Text('Department: All Departments')),
                            ..._departments.map((d) => DropdownMenuItem<int?>(
                                  value: d['id'] as int,
                                  child: Text('Department: ${d['name']}'),
                                )),
                          ],
                          onChanged: (val) {
                            setState(() {
                              _selectedDeptId = val;
                              _currentPage = 1;
                            });
                            _loadUsers();
                          },
                        ),
                      ),
                    ),

                    // Role Filter
                    Container(
                      width: 180,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                                  isExpanded: true,
                          menuMaxHeight: 300,
                          borderRadius: BorderRadius.circular(10),
                          dropdownColor: AppTheme.surfaceWhite,
                          value: _selectedRole,
                          isDense: true,
                          style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                          items: const [
                            DropdownMenuItem<String?>(value: null, child: Text('Role: All Roles')),
                            DropdownMenuItem<String?>(value: 'USER', child: Text('Role: Students / Users')),
                            DropdownMenuItem<String?>(value: 'ADMIN', child: Text('Role: Administrators')),
                          ],
                          onChanged: (val) {
                            setState(() {
                              _selectedRole = val;
                              _currentPage = 1;
                            });
                            _loadUsers();
                          },
                        ),
                      ),
                    ),

                    // Status Filter
                    Container(
                      width: 180,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        border: Border.all(color: AppTheme.border),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<bool?>(
                                  isExpanded: true,
                          menuMaxHeight: 300,
                          borderRadius: BorderRadius.circular(10),
                          dropdownColor: AppTheme.surfaceWhite,
                          value: _selectedIsActive,
                          isDense: true,
                          style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                          items: const [
                            DropdownMenuItem<bool?>(value: null, child: Text('Status: All Statuses')),
                            DropdownMenuItem<bool?>(value: true, child: Text('Status: Active Only')),
                            DropdownMenuItem<bool?>(value: false, child: Text('Status: Deactivated Only')),
                          ],
                          onChanged: (val) {
                            setState(() {
                              _selectedIsActive = val;
                              _currentPage = 1;
                            });
                            _loadUsers();
                          },
                        ),
                      ),
                    ),

                    // Refresh Button
                    OutlinedButton.icon(
                      onPressed: _loadUsers,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh', style: TextStyle(fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),

                    // Download Roster Template (.xlsx)
                    OutlinedButton.icon(
                      onPressed: _downloadTemplate,
                      icon: const Icon(Icons.download_rounded, size: 16),
                      label: const Text('Template (.xlsx)', style: TextStyle(fontSize: 13)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),

                    // Import Roster (.xlsx / .csv)
                    OutlinedButton.icon(
                      onPressed: _showImportRosterDialog,
                      icon: const Icon(Icons.upload_file_rounded, size: 16),
                      label: const Text('Import Roster', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),

                    // Add Single User
                    FilledButton.icon(
                      onPressed: _showAddUserDialog,
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                      label: const Text('Add User', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),

            // User Table Card
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: AppTheme.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('User Directory ($_totalUsers total)',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        Text('Page $_currentPage of $_totalPages',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_isLoading)
                      const AdminContentSkeleton()
                    else if (_error != null)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(child: Text(_error!, style: const TextStyle(color: AppTheme.danger))),
                      )
                    else
                      _buildUsersTable(_users),
                    const SizedBox(height: 16),
                    if (_error == null) _buildPaginationControls(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUsersTable(List<dynamic> users) {
    if (users.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 40),
        alignment: Alignment.center,
        child: const Text('No users found matching current filters.', style: TextStyle(color: AppTheme.textMuted)),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(AppTheme.surfaceSubtle),
        columns: const [
          DataColumn(label: Text('Student / User', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Roll / ID', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Department', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Role', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Total Orders', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Pages Printed', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Spent', style: TextStyle(fontWeight: FontWeight.w700))),
          DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.w700))),
        ],
        rows: users.map((u) {
          final isActive = u['is_active'] == true;
          final role = (u['role'] ?? 'USER').toString().toUpperCase();

          return DataRow(
            cells: [
              DataCell(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(u['full_name'] ?? 'Unnamed User', style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(u['email'] ?? u['phone'] ?? '-', style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ],
                ),
              ),
              DataCell(Text(u['roll_number'] ?? '-')),
              DataCell(
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.primarySurface,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    u['department_name'] ?? 'Unassigned',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primary),
                  ),
                ),
              ),
              DataCell(_buildRoleBadge(role)),
              DataCell(_buildActiveBadge(isActive)),
              DataCell(Text('${u['total_orders'] ?? 0}')),
              DataCell(Text('${u['total_pages'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.bold))),
              DataCell(Text('₹${((u['total_spent'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)}')),
              DataCell(
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      tooltip: 'Edit User Account',
                      onPressed: () => _showEditUserDialog(u),
                    ),
                    IconButton(
                      icon: const Icon(Icons.receipt_long_outlined, size: 18, color: AppTheme.primary),
                      tooltip: 'View Print Jobs',
                      onPressed: () {
                        Navigator.of(context).pushNamed(
                          '/admin/reports',
                          arguments: {'user_id': u['id']},
                        );
                      },
                    ),
                    IconButton(
                      icon: Icon(
                        isActive ? Icons.block_outlined : Icons.check_circle_outline,
                        size: 18,
                        color: isActive ? AppTheme.warning : AppTheme.success,
                      ),
                      tooltip: isActive ? 'Deactivate User' : 'Reactivate User',
                      onPressed: () => _toggleUserStatus(u, !isActive),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, size: 18, color: AppTheme.danger),
                      tooltip: 'Delete User',
                      onPressed: () => _confirmDeleteUser(u),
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

  Widget _buildRoleBadge(String role) {
    final isAdmin = role.contains('ADMIN');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isAdmin ? const Color(0xFFEDE9FE) : AppTheme.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        role,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: isAdmin ? const Color(0xFF7C3AED) : AppTheme.textMuted,
        ),
      ),
    );
  }

  Widget _buildActiveBadge(bool isActive) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isActive ? AppTheme.success.withOpacity(0.12) : AppTheme.danger.withOpacity(0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        isActive ? 'Active' : 'Suspended',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.bold,
          color: isActive ? AppTheme.success : AppTheme.danger,
        ),
      ),
    );
  }

  Widget _buildPaginationControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text('Showing ${_users.isEmpty ? 0 : (_currentPage - 1) * _limit + 1} - ${((_currentPage - 1) * _limit + _users.length)} of $_totalUsers',
            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
        Row(
          children: [
            OutlinedButton(
              onPressed: _currentPage > 1
                  ? () {
                      setState(() => _currentPage--);
                      _loadUsers();
                    }
                  : null,
              child: const Text('Previous'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _currentPage < _totalPages
                  ? () {
                      setState(() => _currentPage++);
                      _loadUsers();
                    }
                  : null,
              child: const Text('Next'),
            ),
          ],
        ),
      ],
    );
  }
}
class NeverScrollableCardImpossiblePhysics extends ScrollPhysics {
  const NeverScrollableCardImpossiblePhysics({super.parent});
  @override
  NeverScrollableCardImpossiblePhysics applyTo(ScrollPhysics? ancestor) {
    return NeverScrollableCardImpossiblePhysics(parent: buildParent(ancestor));
  }
  @override
  bool shouldAcceptUserOffset(ScrollMetrics position) => false;
}
