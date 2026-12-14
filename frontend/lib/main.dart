import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'config/api_config.dart';
import 'config/theme.dart';
import 'screens/upload_screen.dart';
import 'screens/admin_login_screen.dart';
import 'screens/admin/admin_dashboard_screen.dart';
import 'screens/admin/departments_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'screens/admin/reconciliation_screen.dart';
import 'screens/admin/printers_screen.dart';
import 'screens/admin/users_screen.dart';
import 'screens/admin/settings_screen.dart';

import 'services/customer_auth_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await ApiConfig.init();
    await CustomerAuthService().init();
    runApp(const PrintApp());
  } catch (_) {
    runApp(
      MaterialApp(
        theme: AppTheme.userTheme,
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Unable to open secure storage.'),
                const SizedBox(height: 12),
                FilledButton(onPressed: main, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PrintApp extends StatelessWidget {
  const PrintApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Achuppori',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.userTheme,
      initialRoute: '/',
      routes: {
        '/': (_) => const UploadScreen(),
        if (kIsWeb) ...{
          '/admin': (_) => _adminPage(const AdminLoginScreen()),
          '/admin/login': (_) => _adminPage(const AdminLoginScreen()),
          '/admin/dashboard': (_) => _adminPage(const AdminDashboardScreen()),
          '/admin/departments': (_) => _adminPage(const DepartmentsScreen()),
          '/admin/printers': (_) => _adminPage(const PrintersScreen()),
          '/admin/users': (_) => _adminPage(const UsersScreen()),
          '/admin/settings': (_) => _adminPage(const SettingsScreen()),
          '/admin/reconciliation': (_) =>
              _adminPage(const ReconciliationScreen()),
          '/admin/reports': (context) =>
              _reportsPage(ModalRoute.of(context)?.settings.arguments),
        },
      },
      onGenerateRoute: (settings) {
        if (!kIsWeb) {
          return MaterialPageRoute(
            builder: (_) => const UploadScreen(),
            settings: settings,
          );
        }
        final raw = settings.name ?? '';
        final clean = raw.replaceAll(RegExp(r'/+$'), '');
        if (clean == '/admin' || clean == '/admin/login') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const AdminLoginScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/dashboard') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const AdminDashboardScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/departments') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const DepartmentsScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/printers') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const PrintersScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/users') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const UsersScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/reports') {
          return MaterialPageRoute(
            builder: (_) => _reportsPage(settings.arguments),
            settings: settings,
          );
        }
        if (clean == '/admin/reconciliation') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const ReconciliationScreen()),
            settings: settings,
          );
        }
        if (clean == '/admin/settings') {
          return MaterialPageRoute(
            builder: (_) => _adminPage(const SettingsScreen()),
            settings: settings,
          );
        }
        return null;
      },
    );
  }

  Widget _reportsPage(Object? args) {
    final map = args is Map ? args : const {};
    return _adminPage(
      ReportsScreen(
        initialDepartmentId: args is int ? args : map['department_id'] as int?,
        initialPrinterId: args is String ? args : map['printer_id'] as String?,
        initialUserId: map['user_id'] as int?,
      ),
    );
  }

  Widget _adminPage(Widget page) =>
      Theme(data: AppTheme.adminTheme, child: page);
}
