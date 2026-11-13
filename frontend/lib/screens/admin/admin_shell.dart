import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../services/admin_auth_service.dart';
import '../../widgets/admin/admin_primitives.dart';

enum AdminNavSection {
  dashboard,
  departments,
  reports,
  printers,
  users,
  settings,
}

final _sidebarCollapsed = ValueNotifier<bool>(false);

class AdminShell extends StatefulWidget {
  final AdminNavSection currentSection;
  final Widget body;
  final String title;
  final List<Widget>? actions;
  final VoidCallback? onRefresh;
  const AdminShell({
    super.key,
    required this.currentSection,
    required this.body,
    required this.title,
    this.actions,
    this.onRefresh,
  });
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  Map<String, dynamic>? _profile;
  @override
  void initState() {
    super.initState();
    AdminAuthService.currentAdmin().then((value) {
      if (mounted) setState(() => _profile = value);
    });
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AdminDialog(
        title: const Text('Sign out'),
        content: const Text('Sign out of your administrator account?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await AdminAuthService.logout();
    if (mounted) {
      Navigator.of(context)
          .pushNamedAndRemoveUntil('/admin/login', (_) => false);
    }
  }

  void _navigate(AdminNavSection section, {bool drawer = false}) {
    if (drawer) Navigator.of(context).pop();
    if (section == widget.currentSection) return;
    final path = switch (section) {
      AdminNavSection.dashboard => '/admin/dashboard',
      AdminNavSection.departments => '/admin/departments',
      AdminNavSection.reports => '/admin/reports',
      AdminNavSection.printers => '/admin/printers',
      AdminNavSection.users => '/admin/users',
      AdminNavSection.settings => '/admin/settings',
    };
    Navigator.of(context).pushReplacementNamed(path);
  }

  Widget _account({required bool compact}) {
    final email = (_profile?['email'] ?? '').toString();
    return PopupMenuButton<String>(
      tooltip: 'Administrator account',
      position: PopupMenuPosition.over,
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 300),
      onSelected: (value) {
        if (value == 'logout') {
          _logout();
        }
        if (value == 'customer') {
          Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
        }
      },
      itemBuilder: (context) => [
        if (compact && email.isNotEmpty)
          PopupMenuItem(
            enabled: false,
            child: Text(email, overflow: TextOverflow.ellipsis),
          ),
        const PopupMenuItem(
          value: 'customer',
          child: Row(
            children: [
              Icon(Icons.open_in_new, size: 16),
              SizedBox(width: 10),
              Text('User App'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'logout',
          child: Row(
            children: [
              Icon(Icons.logout, size: 16, color: Color(0xFFB42318)),
              SizedBox(width: 10),
              Text('Sign out', style: TextStyle(color: Color(0xFFB42318))),
            ],
          ),
        ),
      ],
      child: Padding(
        padding: EdgeInsets.all(compact ? 8 : 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: AppTheme.primarySurface,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Icon(
                Icons.person_outline,
                size: 19,
                color: AppTheme.primaryDark,
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Administrator',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (email.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Tooltip(
                        message: email,
                        child: Text(
                          email,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.unfold_more,
                size: 16,
                color: AppTheme.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _nav(
    AdminNavSection section,
    String label,
    IconData icon,
    bool collapsed,
    bool drawer,
  ) {
    final selected = section == widget.currentSection;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Tooltip(
          message: collapsed ? label : '',
          child: Material(
            color: selected ? const Color(0xFFEAF0FF) : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _navigate(section, drawer: drawer),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: collapsed
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    Icon(
                      icon,
                      size: 18,
                      color: selected
                          ? AppTheme.primaryDark
                          : AppTheme.textSecondary,
                    ),
                    if (!collapsed) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected
                                ? AppTheme.primaryDark
                                : AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(String title, bool collapsed) => Padding(
    padding: EdgeInsets.fromLTRB(22, collapsed ? 12 : 24, 16, 8),
    child: collapsed
        ? const Divider()
        : Text(
            title,
            style: const TextStyle(
              fontSize: 11,
              color: AppTheme.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
  );

  Widget _sidebar(bool collapsed, {bool drawer = false}) => Container(
    width: collapsed ? 68 : 240,
    decoration: const BoxDecoration(
      color: AppTheme.adminSidebar,
      border: Border(right: BorderSide(color: AppTheme.adminBorder)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 64,
          padding: EdgeInsets.symmetric(horizontal: collapsed ? 6 : 16),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: AppTheme.adminBorder)),
          ),
          child: Row(
            children: [
              if (!collapsed) ...[
                Image.asset(
                  'assets/images/achuppori-logo.png',
                  width: 26,
                  height: 26,
                  fit: BoxFit.contain,
                ),
                const SizedBox(width: 9),
                const Expanded(
                  child: Text(
                    'Achuppori',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              if (collapsed) const Spacer(),
              IconButton(
                tooltip: drawer
                    ? 'Close navigation menu'
                    : collapsed
                    ? 'Expand sidebar'
                    : 'Collapse sidebar',
                onPressed: () {
                  if (drawer) {
                    Navigator.of(context).pop();
                  } else {
                    _sidebarCollapsed.value = !collapsed;
                  }
                },
                icon: Icon(
                  drawer
                      ? Icons.close
                      : collapsed
                      ? Icons.last_page
                      : Icons.first_page,
                  size: 19,
                ),
              ),
              if (collapsed) const Spacer(),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              _group('Workspace', collapsed),
              _nav(
                AdminNavSection.dashboard,
                'Dashboard',
                Icons.space_dashboard_outlined,
                collapsed,
                drawer,
              ),
              _nav(
                AdminNavSection.departments,
                'Departments',
                Icons.business_outlined,
                collapsed,
                drawer,
              ),
              _nav(
                AdminNavSection.reports,
                'Reports',
                Icons.bar_chart_outlined,
                collapsed,
                drawer,
              ),
              _group('Management', collapsed),
              _nav(
                AdminNavSection.printers,
                'Printers',
                Icons.print_outlined,
                collapsed,
                drawer,
              ),
              _nav(
                AdminNavSection.users,
                'Users',
                Icons.people_outline,
                collapsed,
                drawer,
              ),
            ],
          ),
        ),
        _nav(
          AdminNavSection.settings,
          'Settings',
          Icons.settings_outlined,
          collapsed,
          drawer,
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        _account(compact: collapsed),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _sidebarCollapsed,
    builder: (context, collapsed, _) {
      final desktop = MediaQuery.sizeOf(context).width >= 900;
      return Scaffold(
        backgroundColor: AppTheme.adminCanvas,
        drawer: desktop
            ? null
            : Drawer(
                width: 280,
                shape: const RoundedRectangleBorder(),
                child: _sidebar(false, drawer: true),
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (desktop) _sidebar(collapsed),
              Expanded(
                child: Column(
                  children: [
                    Container(
                      height: 64,
                      padding: EdgeInsets.symmetric(
                        horizontal: desktop ? 24 : 12,
                      ),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          bottom: BorderSide(color: AppTheme.adminBorder),
                        ),
                      ),
                      child: Row(
                        children: [
                          if (!desktop) ...[
                            Builder(
                              builder: (context) => IconButton(
                                tooltip: 'Open navigation menu',
                                onPressed: () =>
                                    Scaffold.of(context).openDrawer(),
                                icon: const Icon(Icons.menu, size: 20),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              widget.title,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.3,
                              ),
                            ),
                          ),
                          if (widget.onRefresh != null)
                            IconButton(
                              tooltip: 'Refresh data',
                              onPressed: widget.onRefresh,
                              icon: const Icon(Icons.refresh, size: 18),
                            ),
                          ...?widget.actions,
                          if (!desktop) _account(compact: true),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1640),
                          child: SizedBox.expand(child: widget.body),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
